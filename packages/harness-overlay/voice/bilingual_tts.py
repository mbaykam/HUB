"""Local English Kokoro + Turkish Piper; route each spoken sentence by language."""
import asyncio
import os
import time
from functools import lru_cache
import numpy as np
import onnxruntime as ort
import soxr
from lingua import Language as DetectedLanguage, LanguageDetectorBuilder
from kokoro_onnx import Kokoro
from piper import PiperVoice
from pipecat.services.tts_service import TTSService
from pipecat.services.settings import TTSSettings
from speech_settings import kokoro_paths, piper_paths

SAMPLES = {"en": "Hello. We can talk in English and switch to Turkish whenever you like.",
           "tr": "Merhaba. Türkçe konuşabiliriz; istersen İngilizceye de geçebiliriz."}

@lru_cache(maxsize=1)
def kokoro_runtime():
    model, voices = kokoro_paths()
    # The default ORT pool competes with ASR, VAD and audio on a small CPU.
    options = ort.SessionOptions()
    options.intra_op_num_threads = min(4, max(1, (os.cpu_count() or 2) // 2))
    options.inter_op_num_threads = 1
    return Kokoro.from_session(ort.InferenceSession(str(model), sess_options=options,
                              providers=['CPUExecutionProvider']), str(voices))

@lru_cache(maxsize=2)
def piper_runtime(voice):
    model, _ = piper_paths(voice)
    return PiperVoice.load(str(model))

def phone_loudness(audio, rate, target=-14.):
    """One loudness for every clause, high enough for a phone loudspeaker.

    The voices come out about 6 dB lower and differ by up to 8 dB between
    voices, languages and even clauses. Only peaks above .7 are rounded off.
    """
    samples = np.frombuffer(audio, dtype='<i2').astype(np.float32) / 32768
    window = max(1, rate // 50)
    if len(samples) < window: return audio
    energy = (samples[:len(samples) // window * window].reshape(-1, window) ** 2).mean(axis=1)
    if energy.max() < 1e-6: return audio
    level = 10 * np.log10(energy[energy > energy.max() * .003].mean())
    samples = samples * 10 ** (min(12., target - level) / 20)
    over = np.abs(samples) > .7
    samples[over] = np.sign(samples[over]) * (.7 + .28 * np.tanh((np.abs(samples[over]) - .7) / .28))
    return np.rint(samples * 32767).astype('<i2').tobytes()

def spoken_pause(text):
    """Seconds of rest after a piece: what its last sign asks for."""
    end = text.rstrip().rstrip('"\'”’)»')[-1:]
    return .38 if end in ('.', '!', '?', '…') else .25 if end in (';', ':') else .16 if end == ',' else .05

def natural_pause(audio, rate, text, pauses=1.):
    """The voices put about half a second of silence on both sides of every
    piece, so each comma became a full second of nothing. Keep the words with
    their soft edges and rest as long as a person would."""
    samples = np.frombuffer(audio, dtype='<i2')
    window = max(1, rate // 100)
    if len(samples) < window: return audio
    count = len(samples) // window
    level = np.sqrt((samples[:count * window].reshape(-1, window).astype(np.float32) ** 2).mean(axis=1))
    heard = np.flatnonzero(level > max(level.max() * .01, 30.))
    if not len(heard): return audio
    start = max(0, int(heard[0]) - 3) * window
    # The last incomplete window belongs to the end when the sound reaches it.
    last = int(heard[-1]) + 5
    end = len(samples) if last >= count else last * window
    rest = np.zeros(max(0, int(rate * spoken_pause(text) * pauses) - (end - (int(heard[-1]) + 1) * window)), dtype='<i2')
    return np.concatenate([samples[start:end], rest]).astype('<i2').tobytes()

class LocalSpeechSynthesizer:
    def __init__(self, settings):
        self.settings = settings
        self.detector = LanguageDetectorBuilder.from_languages(DetectedLanguage.ENGLISH, DetectedLanguage.TURKISH).build()
        self.kokoro = None
        self.piper = None
        if settings["engine"] in ("kokoro", "bilingual"):
            self.kokoro = kokoro_runtime()
        if settings["engine"] in ("piper", "bilingual"):
            self.piper = piper_runtime(settings.get("turkishVoice", settings["voice"]))

    def language(self, text, hint="en"):
        forced = self.settings.get("language", "auto")
        if forced != "auto":
            return forced
        if self.settings["engine"] == "piper":
            return "tr" if self.settings["voice"].startswith("tr_") else "en"
        if self.settings["engine"] == "kokoro":
            return "en"
        found = self.detector.detect_language_of(text)
        return "tr" if found == DetectedLanguage.TURKISH else "en" if found == DetectedLanguage.ENGLISH else hint

    def synthesize(self, text, hint="en"):
        language = self.language(text, hint)
        if self.piper is not None and (self.kokoro is None or language == "tr"):
            return b"".join(chunk.audio_int16_bytes for chunk in self.piper.synthesize(text)), self.piper.config.sample_rate
        voice = self.settings["voice"]
        samples, rate = self.kokoro.create(text, voice=voice, speed=1.0, lang="en-gb" if voice.startswith("b") else "en-us")
        return (np.clip(samples, -1, 1) * 32767).astype("<i2").tobytes(), rate

class BilingualTTSService(TTSService):
    def __init__(self, speech, *, health=None, **kwargs):
        super().__init__(push_start_frame=True, push_stop_frames=True,
                         settings=TTSSettings(model=speech['model'], voice=speech["voice"], language=None), **kwargs)
        from speech_segments import SpeechSegmentAggregator
        self._text_aggregator = SpeechSegmentAggregator()
        self.pauses = speech.get('pauses', 1.)
        if speech['engine'] == 'supertonic':
            from supertonic_tts import SupertonicSynthesizer
            self.synthesizer = SupertonicSynthesizer(speech)
        else:
            self.synthesizer = LocalSpeechSynthesizer(speech)
        self.health = health
        self._synthesis_lock = asyncio.Lock()

    async def run_tts(self, text, context_id):
        # Only the first short piece of an answer, while the caller waits.
        quick = (hasattr(self.synthesizer, 'quick_steps') and len(text) <= 60
                 and bool(self.health) and self.health.first_text_at is not None and self.health.first_pcm_at is None)
        def synthesize_call_audio():
            audio, rate = self.synthesizer.synthesize(text, quick=True) if quick else self.synthesizer.synthesize(text)
            audio = natural_pause(phone_loudness(audio, rate), rate, text, self.pauses)
            # Pipecat keeps one streaming resampler for this TTS service. Piper
            # returns 22050 Hz, Kokoro 24000 Hz: changing its input rate on a
            # language switch makes later sentences fail silently. Normalize
            # each already-buffered sentence before it enters that stream.
            if rate != self.sample_rate:
                samples = soxr.resample(np.frombuffer(audio, dtype='<i2').astype(np.float32),
                                       rate, self.sample_rate)
                audio = np.rint(np.clip(samples, -32768, 32767)).astype('<i2').tobytes()
            return audio, self.sample_rate
        if self.health:
            self.health.synthesizing += 1
            if not self.health.bot_speaking:self.health.stage = 'thinking'
        try:
            began = time.perf_counter()
            async with self._synthesis_lock:
                task = asyncio.create_task(asyncio.to_thread(synthesize_call_audio))
                try:
                    audio, rate = await asyncio.shield(task)
                except asyncio.CancelledError:
                    # Stop playback immediately through Pipecat, but let the
                    # bounded CPU synthesis finish before this voice is reused.
                    # Its abandoned PCM must never enter a later response.
                    await task
                    raise
            if self.health:
                self.health.tts_ms = round((time.perf_counter() - began) * 1000)
                if audio and self.health.first_pcm_at is None:
                    self.health.first_pcm_at = time.perf_counter()
                if self.health.playback_gate:
                    self.health.playback_gate.note_segment(text, len(audio)/2/rate)
            async def chunks():
                for start in range(0, len(audio), rate // 5 * 2):
                    yield audio[start:start + rate // 5 * 2]
            async for frame in self._stream_audio_frames_from_iterator(chunks(), in_sample_rate=rate, context_id=context_id):
                yield frame
        finally:
            if self.health:self.health.synthesizing -= 1
