"""Early useful phrases preserve words/numbers and clear interrupted buffers."""
import sys
from pathlib import Path
import pytest
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'packages/harness-overlay/voice'))
from speech_segments import SpeechSegmentAggregator
from speech_health import SpeechHealth


@pytest.mark.asyncio
async def test_first_clause_can_be_spoken_before_the_whole_reply_arrives():
    aggregator = SpeechSegmentAggregator(first_words=6, later_words=10)
    parts = [part.text async for part in aggregator.aggregate('Yes I can hear you clearly ')]
    assert parts == ['Yes I can hear you clearly']
    assert aggregator.text.text == ''
    parts += [part.text async for part in aggregator.aggregate('and we can continue in Turkish or English whenever you like.')]
    tail = await aggregator.flush()
    if tail:
        parts.append(tail.text)
    assert ' '.join(parts) == 'Yes I can hear you clearly and we can continue in Turkish or English whenever you like.'


@pytest.mark.asyncio
async def test_streamed_decimal_and_url_are_not_cut_and_interrupt_discards_old_words():
    aggregator = SpeechSegmentAggregator(first_words=5)
    assert not [part async for part in aggregator.aggregate('The current price is 29.')]
    assert not [part async for part in aggregator.aggregate('95 dollars ')]
    parts = [part.text async for part in aggregator.aggregate('right now and the source is https://example.com/quote.')]
    tail = await aggregator.flush()
    if tail:
        parts.append(tail.text)
    joined = ' '.join(parts)
    assert '29.95' in joined and 'https://example.com/quote.' in joined
    await _buffer(aggregator, 'Old unfinished words')
    await aggregator.handle_interruption()
    assert await aggregator.flush() is None
    parts = [part.text async for part in aggregator.aggregate('Merhaba seni gayet iyi duyuyorum ')]
    assert parts and parts[0].startswith('Merhaba')


def test_every_clause_is_equally_loud_on_a_phone_and_never_clips():
    import numpy as np
    from bilingual_tts import phone_loudness
    rate = 24000; t = np.arange(rate * 2) / rate
    voice = np.sin(2 * np.pi * 180 * t) * (.55 + .45 * np.sin(2 * np.pi * 3 * t)) * (t % 1 < .8)
    levels = []
    for gain in (.12, .3, .9):
        out = np.frombuffer(phone_loudness((voice * gain * 32767).astype('<i2').tobytes(), rate), '<i2') / 32768
        assert len(out) == len(voice) and np.abs(out).max() < .99
        levels.append(10 * np.log10((out[voice != 0] ** 2).mean()))
    assert max(levels) - min(levels) < 1.5, levels
    assert min(levels) > -17, levels
    silence = bytes(9600)
    assert phone_loudness(silence, rate) == silence


def test_the_rest_between_pieces_is_what_a_person_would_take():
    import numpy as np
    from bilingual_tts import natural_pause
    rate = 44100
    # Half a second of near silence on both sides, a word, and a soft ending.
    word = np.sin(2 * np.pi * 200 * np.arange(rate) / rate) * np.linspace(1, .03, rate) * 12000
    hiss = np.random.default_rng(1).normal(0, 6, rate // 2)
    audio = np.concatenate([hiss, word, hiss]).astype('<i2').tobytes()
    for text, rest in (('red, green,', .16), ('It is here.', .38), ('Is it "here?"', .38), ('and then', .05), ('as follows:', .25)):
        out = np.frombuffer(natural_pause(audio, rate, text), '<i2')
        assert abs(len(out) / rate - 1 - rest) < .06, (text, len(out) / rate)
        # Nothing of the word is lost, its soft ending included.
        assert np.abs(out).max() == np.abs(word.astype('<i2')).max()
        assert (np.abs(out) > 200).sum() >= (np.abs(word) > 201).sum() - 2
    assert natural_pause(bytes(9600), rate, 'x.') == bytes(9600)


@pytest.mark.asyncio
async def test_a_long_answer_is_not_chopped_at_every_comma():
    text = ('I found a few good ones, and the best match is the wool jacket from the outlet shop, which is on sale this week. '
            'It comes in two colours, red and green, and they still have your size. Do you want me to open it?')
    aggregator = SpeechSegmentAggregator()
    parts = [part.text async for part in aggregator.aggregate(text)]
    tail = await aggregator.flush()
    if tail: parts.append(tail.text)
    assert ' '.join(parts) == text
    assert parts == ['I found a few good ones,', 'and the best match is the wool jacket from the outlet shop,', 'which is on sale this week.',
                     'It comes in two colours, red and green, and they still have your size.', 'Do you want me to open it?']


@pytest.mark.asyncio
@pytest.mark.parametrize('text, expected', [
    # A long sentence starts at its first comma, and its last word is never said alone.
    ('Kütüphane kitaplarını, mavi ceketi ve kuzeninin doğum günü hediyesini hatırlatmamı istemiştin.', 1),
    ('Üç tane ucuz uçuş buldum, en erken olanı kahvaltıdan önce kalkıyor.', 2),
    ('The recipe needs two onions, some garlic and a spoon of tomato paste.', 2),
    ('It costs 3,5 liras and 1,200 points today.', 1),
])
async def test_a_sentence_is_cut_where_people_breathe(text, expected):
    aggregator = SpeechSegmentAggregator()
    parts = [part.text async for part in aggregator.aggregate(text)]
    tail = await aggregator.flush()
    if tail: parts.append(tail.text)
    assert ' '.join(parts) == text
    assert len(parts) == expected, parts
    assert all(len(part.split()) > 2 for part in parts), parts


async def _buffer(aggregator, text):
    return [part async for part in aggregator.aggregate(text)]


@pytest.mark.asyncio
@pytest.mark.parametrize('failure', [PermissionError, LookupError])
async def test_unavailable_sentence_tokenizer_preserves_every_streamed_word(monkeypatch, failure):
    import pipecat.utils.text.simple_text_aggregator as parent
    calls=[]
    def unavailable(text):
        calls.append(text)
        raise failure('Unavailable tokenizer fixture')
    monkeypatch.setattr(parent, 'match_endofsentence', unavailable)
    text='Yes. The price is 29.95 dollars today. Türkçe konuşmaya devam edebiliriz. Read https://example.com/quote for the source.'
    aggregator=SpeechSegmentAggregator(first_words=6,later_words=10)
    parts=[]
    for offset in range(0,len(text),3):
        parts.extend([p.text async for p in aggregator.aggregate(text[offset:offset+3])])
    tail=await aggregator.flush()
    if tail:parts.append(tail.text)
    assert ''.join(''.join(parts).split()) == ''.join(text.split())
    assert len(calls)==1, 'Do not keep retrying a failed filesystem read during speech'
    assert '29.95' in ' '.join(parts) and 'https://example.com/quote' in ' '.join(parts)


def test_turn_timing_contains_only_relative_durations_and_resets():
    health = SpeechHealth()
    health.last_input_sound = 1.0
    health.begin_turn()
    health.model_start_at = 2.0
    health.first_text_at = 3.0
    health.first_pcm_at = 3.5
    health.first_playback_at = 3.6
    assert health.snapshot()['timing']['modelFirstTextMs'] == 1000
    assert health.snapshot()['timing']['firstPcmAfterSoundMs'] == 2500
    health.begin_turn()
    assert health.snapshot()['timing']['firstPcmAfterSoundMs'] is None
