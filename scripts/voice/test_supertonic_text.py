"""What reaches the multilingual voice. The engine itself is replaced."""
from pathlib import Path
import sys
from types import SimpleNamespace

import numpy as np
import pytest

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'packages/harness-overlay/voice'))
import supertonic_tts
from speech_segments import SpeechSegmentAggregator


@pytest.fixture
def voice(monkeypatch):
    said = []

    def synthesize(text, *, lang, **_):
        said.append((lang, text))
        return np.zeros(100, dtype=np.float32), None
    engine = SimpleNamespace(sample_rate=44100, get_voice_style=lambda name: name, synthesize=synthesize, model=SimpleNamespace(
        text_processor=SimpleNamespace(validate_text=lambda text: (False, [char for char in set(text) if char in '\u27f6\u2318']))))
    monkeypatch.setattr(supertonic_tts, 'supertonic_runtime', lambda: engine)
    speaker = supertonic_tts.SupertonicSynthesizer({'voice': 'F1', 'language': 'auto'})
    return SimpleNamespace(speaker=speaker, said=said)


def test_a_bare_number_keeps_the_language_of_the_sentence_before_it(voice):
    voice.speaker.synthesize('Bitcoin bugün şu fiyattan işlem görüyor:')
    voice.speaker.synthesize('49.334,')
    voice.speaker.synthesize('And now we are talking in English again:')
    voice.speaker.synthesize('49,334.')
    assert [lang for lang, _ in voice.said] == ['tr', 'tr', 'en', 'en']
    assert voice.said[1][1] == 'kırk dokuz bin üç yüz otuz dört,'
    assert voice.said[3][1] == 'forty-nine thousand three hundred thirty-four.'


def test_an_unknown_sign_does_not_silence_the_sentence(voice):
    voice.speaker.synthesize('This \u27f6 is a sentence with a sign.')
    assert '\u27f6' not in voice.said[0][1] and 'is a sentence' in voice.said[0][1]


def test_only_signs_are_a_short_rest_and_never_reach_the_engine(voice):
    audio, rate = voice.speaker.synthesize('\u2318 \u27f6')
    assert not voice.said and len(audio) == rate // 10 * 2


@pytest.mark.asyncio
@pytest.mark.parametrize('text', [
    'Bitcoin yaklaşık 49.334 ABD doları, günlük yüzde 1,05 düşüşte. Ücret 1.250,50 ₺ ve saat 17:35 olacak, haberin olsun.',
    'Bitcoin is about 49,334.50 US dollars today, down about 1.05 percent, and it costs $1,249.99 at 17:35 on December 26.',
])
async def test_a_streamed_number_is_never_cut_in_two(text):
    pieces, cutter = [], SpeechSegmentAggregator()
    for start in range(0, len(text), 3):
        async for piece in cutter.aggregate(text[start:start + 3]):
            pieces.append(piece.text)
    if rest := await cutter.flush():
        pieces.append(rest.text)
    assert ' '.join(' '.join(pieces).split()) == text
    whole = [word for word in text.split() if any(char.isdigit() for char in word)]
    assert [word for piece in pieces for word in piece.split() if any(char.isdigit() for char in word)] == whole
