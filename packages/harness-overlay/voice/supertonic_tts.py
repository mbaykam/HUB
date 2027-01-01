"""Offline Supertonic 3: one speaker style for English and Turkish."""
from functools import lru_cache
import numpy as np
from lingua import Language, LanguageDetectorBuilder
from speech_settings import supertonic_path, SUPERTONIC_VOICES
from spoken_numbers import spoken_numbers


NORMAL_SPEED = 1.05  # The engine's own.


@lru_cache(maxsize=1)
def supertonic_runtime():
    from supertonic import TTS
    return TTS(model='supertonic-3', model_dir=supertonic_path(), auto_download=False,
               intra_op_num_threads=4, inter_op_num_threads=1)


class SupertonicSynthesizer:
    def __init__(self, settings):
        turkish = settings.get('turkishVoice', settings.get('voice'))
        if settings.get('voice') not in SUPERTONIC_VOICES or turkish not in SUPERTONIC_VOICES:
            raise ValueError('Unsupported multilingual voice')
        self.settings = settings
        self.runtime = supertonic_runtime()
        self.style = self.runtime.get_voice_style(settings['voice'])
        self.turkish_style = self.style if turkish == settings['voice'] else self.runtime.get_voice_style(turkish)
        self.detector = LanguageDetectorBuilder.from_languages(Language.ENGLISH, Language.TURKISH).build()
        self.last = None

    def language(self, text, hint=None):
        forced = self.settings.get('language', 'auto')
        if forced != 'auto':
            return forced
        # A piece such as "49.334," has no language of its own: it belongs to
        # the sentence before it.
        found = self.detector.detect_language_of(text) if sum(char.isalpha() for char in text) > 2 else None
        if found is None:
            return hint or self.last or 'en'
        self.last = 'tr' if found == Language.TURKISH else 'en'
        return self.last

    def speakable(self, text):
        """One sign the voice does not know made it refuse the whole sentence."""
        _, unknown = self.runtime.model.text_processor.validate_text(text)
        return text.translate({ord(char): ' ' for char in ''.join(unknown)})

    # The first words of an English answer are made in fewer steps, so that the
    # voice starts about 0.2 seconds sooner. Turkish loses clarity with fewer
    # steps (measured with a recogniser), so it always gets all of them.
    quick_steps = 4

    def synthesize(self, text, hint=None, quick=False):
        language = self.language(text, hint)
        said = self.speakable(spoken_numbers(text, language))
        if not any(char.isalnum() for char in said):
            return bytes(self.runtime.sample_rate // 10 * 2), self.runtime.sample_rate
        steps = self.settings.get('steps', 6)
        samples, _ = self.runtime.synthesize(said, voice_style=self.turkish_style if language == 'tr' else self.style,
            lang=language, total_steps=min(steps, self.quick_steps) if quick and language == 'en' else steps, speed=self.settings.get('speed', NORMAL_SPEED))
        samples = np.asarray(samples, dtype=np.float32).reshape(-1)
        if not np.isfinite(samples).all():
            raise RuntimeError('Invalid speech audio')
        return (np.clip(samples, -1, 1) * 32767).astype('<i2').tobytes(), self.runtime.sample_rate
