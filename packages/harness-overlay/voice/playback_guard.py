"""Per-call speakerphone protection through synthesis, playback and its tail.

Browser/Telegram echo cancellation is best effort. Verify foreground microphone
candidates against a bounded RAM-only reference of sent audio before admitting
an interruption. Capture stays open; discarded candidates become silence in the
downstream STT/VAD clock. No audio is written or sent to a separate model.
"""
import asyncio
import time
import re
from difflib import SequenceMatcher
from dataclasses import dataclass
from dataclasses import replace
from echo_audio import EchoAudioVerifier
from pipecat.frames.frames import (BotStartedSpeakingFrame, BotStoppedSpeakingFrame,
    DataFrame, InputAudioRawFrame, OutputAudioRawFrame, InterimTranscriptionFrame, TranscriptionFrame,
    InterruptionFrame, LLMFullResponseStartFrame, LLMFullResponseEndFrame,
    LLMTextFrame, TTSSpeakFrame,
    VADUserStartedSpeakingFrame, VADUserStoppedSpeakingFrame)
from pipecat.processors.frame_processor import FrameDirection, FrameProcessor


@dataclass
class SpokenReplyFinishedFrame(DataFrame):
    """Ordered behind TTS contexts and transport audio; never a client event."""
    reply_id: int


class PlaybackGate:
    def __init__(self, *, tail_seconds=.9, clock=time.perf_counter, barge_in=False, foreground=lambda: True):
        self.tail_seconds = tail_seconds
        self.clock = clock
        self.speaking = False
        self.until = 0
        self.generation = 0
        self.suppressed_frames = 0
        self.pending_replies = set()
        self.barge_in = barge_in
        self.foreground = foreground
        self.spoken_words = []
        self.spoken_text = ''
        self.acoustic = EchoAudioVerifier(clock)

    @property
    def input_blocked(self):
        return self.blocked and not (self.barge_in and self.foreground())

    def remember_spoken(self, text):
        # LLM frames may split inside a word. Re-tokenize the assembled text,
        # rather than treating every streaming chunk as a separate word.
        self.spoken_text = (self.spoken_text + text)[-20000:]
        self.spoken_words = re.findall(r"[^\W_]+", self.spoken_text.casefold())[-2000:]

    def accepts_transcript(self, text, *, final=False):
        if self.input_blocked:
            return False
        # PCM admission precedes ASR. Wrong words in a returned-speaker draft
        # cannot bypass this check, and verified users may repeat our own words.
        words = re.findall(r"[^\W_]+", text.casefold())
        if self.barge_in and self.foreground() and self.acoustic.watching:
            # Admitted audio can still carry the loudspeaker's echo under the
            # caller's voice. A caller may repeat one word of the reply, but
            # two or more words exactly as the reply says them ("teşekkür
            # ederim" from "İyiyim, teşekkür ederim") are its echo, and so are
            # three or more that mostly follow it.
            return self.acoustic.human and bool(words) and not (
                len(words) >= 2 and self.says_reply_phrase(words) or len(words) >= 3 and self.repeats_reply(words))
        if not self.blocked:
            return True
        if not words:
            return False
        # AEC on the caller's device remains the first layer. Reject acoustic
        # leakage of the actual spoken response before it can interrupt itself.
        candidate = ' '.join(words)
        if candidate in ' '.join(self.spoken_words):
            return False
        if len(words) >= 3 and self.repeats_reply(words):
            return False
        return len(words) >= 2 or final and len(candidate) >= 3

    def says_reply_phrase(self, words):
        """These words appear one after another, whole, in what is being said."""
        n = len(words)
        return any(self.spoken_words[i:i + n] == words for i in range(len(self.spoken_words) - n + 1))

    def repeats_reply(self, words):
        """Most of these words appear, in order, in what is being said."""
        if ' '.join(words) in ' '.join(self.spoken_words):
            return True
        match = SequenceMatcher(None, words, self.spoken_words, autojunk=False)
        return sum(block.size for block in match.get_matching_blocks()) / len(words) >= .82

    @property
    def blocked(self):
        return self.speaking or bool(self.pending_replies) or self.clock() < self.until

    @property
    def reason(self):
        return ('playback' if self.speaking else 'reply' if self.pending_replies
                else 'echo-tail' if self.blocked else None)

    def begin_reply(self, reply_id):
        if reply_id not in self.pending_replies:
            self.pending_replies.add(reply_id)
            # Invalidate a decode that began before the response was queued.
            self.generation += 1
            self.acoustic.reset_admission()

    def finish_reply(self, reply_id):
        if reply_id in self.pending_replies:
            self.pending_replies.remove(reply_id)
            self.until = max(self.until, self.clock() + self.tail_seconds)

    def interrupt_reply(self):
        # Explicit Interrupt cancels queued synthesis. Actual playback still
        # needs its transport stop signal and acoustic tail before unmuting.
        self.pending_replies.clear()

    def observe(self, frame):
        if isinstance(frame, BotStartedSpeakingFrame) and not self.speaking:
            self.speaking = True
            self.generation += 1
        elif isinstance(frame, BotStoppedSpeakingFrame) and self.speaking:
            self.speaking = False
            self.until = self.clock() + self.tail_seconds
        # Interruption/error frames cannot open the microphone. Only the audio
        # transport's actual stopped signal starts the release countdown.


class SpokenReplyProbe(FrameProcessor):
    """Hold input from the first spoken text until all of that reply plays.

    BotStopped can occur between slow sentences. A data-frame marker survives
    neither interruption nor cancellation, and both TTS and the output transport
    order it after their audio queues. A stale marker cannot release a new reply.
    """
    def __init__(self, gate):
        super().__init__()
        self.gate = gate
        self.reply_id = None

    async def process_frame(self, frame, direction):
        await super().process_frame(frame, direction)
        if isinstance(frame, InterruptionFrame):
            self.gate.interrupt_reply()
            self.reply_id = None
        if direction == FrameDirection.DOWNSTREAM:
            if isinstance(frame, LLMFullResponseStartFrame):
                self.reply_id = frame.id
                self.gate.spoken_words.clear()
                self.gate.spoken_text = ''
            elif isinstance(frame, LLMTextFrame) and not frame.skip_tts and frame.text.strip():
                self.gate.remember_spoken(frame.text)
                if self.reply_id is None:
                    self.reply_id = frame.id
                self.gate.begin_reply(self.reply_id)
            elif isinstance(frame, TTSSpeakFrame) and frame.text.strip():
                self.gate.remember_spoken(frame.text)
                self.gate.begin_reply(frame.id)
                await self.push_frame(frame, direction)
                await self.push_frame(SpokenReplyFinishedFrame(frame.id), direction)
                return
            elif isinstance(frame, LLMFullResponseEndFrame):
                reply_id, self.reply_id = self.reply_id, None
                await self.push_frame(frame, direction)
                if reply_id in self.gate.pending_replies:
                    await self.push_frame(SpokenReplyFinishedFrame(reply_id), direction)
                return
        await self.push_frame(frame, direction)


class PlaybackOutputProbe(FrameProcessor):
    def __init__(self, gate):
        super().__init__()
        self.gate = gate

    async def process_frame(self, frame, direction):
        await super().process_frame(frame, direction)
        if isinstance(frame, SpokenReplyFinishedFrame):
            if direction == FrameDirection.DOWNSTREAM:
                self.gate.finish_reply(frame.reply_id)
            return
        self.gate.observe(frame)
        if self.gate.barge_in and direction == FrameDirection.DOWNSTREAM and isinstance(frame, OutputAudioRawFrame):
            self.gate.acoustic.render(frame.audio,frame.sample_rate,frame.num_channels)
        await self.push_frame(frame, direction)


class PlaybackInputGuard(FrameProcessor):
    def __init__(self, gate, *, mask_audio=True, health=None, speech_vad=None):
        super().__init__()
        self.gate = gate
        self.mask_audio = mask_audio
        self.health = health
        self.speech_vad = speech_vad
        self.pending_audio = []
        self.pending_seconds = self.voiced_seconds = self.window_voiced = 0
        self.tail_frames = 0
        self.vad_failed = False

    def clear_pending(self):
        self.pending_audio.clear()
        self.pending_seconds = self.voiced_seconds = self.window_voiced = 0
        self.tail_frames = 0

    async def verify_audio(self, frame, direction):
        evidence=self.gate.acoustic
        if evidence.watching and not evidence.human:
            evidence.verdict='checking'
            duration=len(frame.audio)/max(1,frame.sample_rate*frame.num_channels*2)
            self.pending_audio.append(frame);self.pending_seconds+=duration
            if self.speech_vad and not self.vad_failed:
                try:
                    from pipecat.audio.vad.vad_analyzer import VADState
                    state=await self.speech_vad.analyze_audio(frame.audio)
                    if state in (VADState.STARTING,VADState.SPEAKING):self.voiced_seconds+=duration
                except Exception:
                    # A secondary detector failure must not disable speaking.
                    self.vad_failed=True;self.voiced_seconds+=duration
            else:self.voiced_seconds+=duration
            # Capture remains active; preserve VAD/STT clocks while the actual
            # candidate stays in bounded RAM. It is replayed only if accepted.
            await self.push_frame(replace(frame,audio=bytes(len(frame.audio))),direction)
            # Each further caller-like window is judged on its own: decide on the
            # newest window, while all held audio stays ready for replay.
            if self.pending_seconds>=evidence.window_seconds*(evidence.streak+1):
                newest=[];seconds=0
                for buffered in reversed(self.pending_audio):
                    if seconds>=evidence.window_seconds-1e-6:break
                    seconds+=len(buffered.audio)/max(1,buffered.sample_rate*buffered.num_channels*2)
                    newest.insert(0,buffered)
                pcm=b''.join(f.audio for f in (newest if evidence.streak else self.pending_audio))
                voiced=self.voiced_seconds-self.window_voiced
                verdict=evidence.decide(pcm,frame.sample_rate,frame.num_channels,speech=voiced>=.08)
                if verdict is None:
                    self.window_voiced=self.voiced_seconds
                elif verdict:
                    for buffered in self.pending_audio:await self.push_frame(buffered,direction)
                    self.clear_pending()
                else:
                    if self.health:self.health.partial_text=''
                    # Keep a short overlap so a quiet first syllable near the
                    # decision boundary can be verified with the next window.
                    tail=[];seconds=0
                    for buffered in reversed(self.pending_audio):
                        seconds+=len(buffered.audio)/(buffered.sample_rate*buffered.num_channels*2)
                        if seconds>.12+1e-6:break
                        tail.insert(0,buffered)
                    voiced=min(self.voiced_seconds,.12);self.clear_pending()
                    self.pending_audio=tail;self.tail_frames=len(tail)
                    self.pending_seconds=sum(len(f.audio)/(f.sample_rate*f.num_channels*2) for f in tail)
                    self.voiced_seconds=voiced
            return True
        if self.pending_audio:
            for buffered in self.pending_audio[self.tail_frames:]:await self.push_frame(buffered,direction)
            self.clear_pending()
        return False

    async def process_frame(self, frame, direction):
        await super().process_frame(frame, direction)
        if isinstance(frame, (InterimTranscriptionFrame, TranscriptionFrame)) and not self.gate.accepts_transcript(frame.text, final=not isinstance(frame, InterimTranscriptionFrame)):
            if self.health:
                self.health.partial_text = ''
            return
        if self.gate.input_blocked:
            self.clear_pending()
            if isinstance(frame, InputAudioRawFrame) and self.mask_audio:
                self.gate.suppressed_frames += 1
                # VAD must see silence, rather than retaining the previous
                # speaking state or having its clock stop during bot playback.
                frame.audio = bytes(len(frame.audio))
            elif isinstance(frame, (InterimTranscriptionFrame, TranscriptionFrame,
                                    VADUserStartedSpeakingFrame, VADUserStoppedSpeakingFrame)):
                return
        elif self.mask_audio and isinstance(frame,InputAudioRawFrame) and self.gate.barge_in and self.gate.foreground():
            if await self.verify_audio(frame,direction):return
        await self.push_frame(frame, direction)

    async def cleanup(self):
        self.clear_pending()
        if self.mask_audio:self.gate.acoustic.clear()
        if self.speech_vad and hasattr(self.speech_vad,'cleanup'):await self.speech_vad.cleanup()
        await super().cleanup()


class EchoProtectedSTTMixin:
    """Respect the gate before buffering and discard decoding from an old turn.

SegmentedSTTService does not honor its base service's mute flag when buffering.
Clearing PCM/drafts is essential: otherwise echoed words reappear after unmute.
The ASR stream is reset only at the next real VAD start, never concurrently with
an in-flight decoder. Cancellation also waits for that bounded decode to finish.
"""
    def init_playback_guard(self, gate):
        self.playback_gate = gate
        self._playback_generation = gate.generation if gate else 0
        self._decode_lock = asyncio.Lock()

    def playback_suppressed(self):
        gate = self.playback_gate
        changed = bool(gate and gate.generation != self._playback_generation)
        if changed:
            self._playback_generation = gate.generation
        blocked = bool(gate and gate.input_blocked)
        if changed or blocked:
            self._audio_buffer.clear()
            self._user_speaking = False
            for name in ('pending', '_preview_buffer'):
                value = getattr(self, name, None)
                if value is not None: value.clear()
            self.previous_draft = ''
            self._preview_words = ''
            self._preview_language = None
            if self.health: self.health.partial_text = ''
        return blocked

    def decode_generation(self):
        return self.playback_gate.generation if self.playback_gate else 0

    def accepts_decode(self, generation):
        return not self.playback_suppressed() and self.decode_generation() == generation

    async def decode(self, function, *args):
        async with self._decode_lock:
            task = asyncio.create_task(asyncio.to_thread(function, *args))
            try:
                return await asyncio.shield(task)
            except asyncio.CancelledError:
                await task
                raise

    async def process_frame(self, frame, direction):
        blocked = self.playback_suppressed()
        if isinstance(frame, (VADUserStartedSpeakingFrame, VADUserStoppedSpeakingFrame)):
            if blocked or isinstance(frame, VADUserStoppedSpeakingFrame) and not self._user_speaking:
                return
        await super().process_frame(frame, direction)
