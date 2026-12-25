"""Synthetic acoustic/transport fixtures, not a phone or microphone acceptance test."""
import asyncio
import sys
from pathlib import Path
import numpy as np
import pytest
sys.path.insert(0,str(Path(__file__).resolve().parents[2]/'packages/harness-overlay/voice'))
from echo_audio import EchoAudioVerifier
from playback_guard import PlaybackGate,PlaybackInputGuard,PlaybackOutputProbe
from pipecat.frames.frames import InputAudioRawFrame,OutputAudioRawFrame,BotStartedSpeakingFrame,InterimTranscriptionFrame
from pipecat.processors.frame_processor import FrameDirection

def pcm(audio):return (np.clip(audio,-1,1)*32767).astype('<i2').tobytes()
def voice(seed,seconds=2,rate=16000):
    rng=np.random.default_rng(seed);t=np.arange(int(seconds*rate))/rate
    f=135+seed*27+22*np.sin(t*9+seed)
    phase=2*np.pi*np.cumsum(f)/rate
    envelope=(.25+.75*np.sin(t*11+seed)**2)*(.8+.2*np.sin(t*37))
    return envelope*(.3*np.sin(phase)+.12*np.sin(phase*2)+.06*np.sin(phase*3))+.004*rng.normal(size=len(t))

def test_delayed_gain_filtered_echo_is_detected_without_any_transcript_or_equal_words():
    now=[10.];v=EchoAudioVerifier(clock=lambda:now[0]);source=voice(1);v.render(pcm(source),16000)
    # A room/speaker response changes both amplitude and phase.
    filtered=np.convolve(source,[.38,.17,-.05,.08],mode='full')[:len(source)]
    mic=filtered[16000:16000+5120]
    assert v.echo_score(v.samples(pcm(mic),16000))>=.88
    assert not v.decide(pcm(mic),16000,speech=True)
    assert v.verdict=='echo' and v.rejected==1
    now[0]+=2;assert not v.watching

def test_independent_overlapping_voice_is_not_rejected_even_while_echo_is_present():
    v=EchoAudioVerifier();source=voice(1);v.render(pcm(source),16000)
    echo=source[16000:31360]*.4;human=voice(4,seconds=.96)*.9;mixed=echo+human
    assert v.decide(pcm(mixed[:5120]),16000,speech=True) is None and not v.human
    # How loud this caller is is not known yet: three windows, not two.
    assert v.decide(pcm(mixed[5120:10240]),16000,speech=True) is None
    assert v.decide(pcm(mixed[10240:]),16000,speech=True)
    assert v.human and v.verdict=='human'

def test_one_caller_like_window_then_echo_does_not_open_the_microphone():
    # Distorted loudspeaker echo can pass for a caller for one window; the
    # next window of plain echo must reset the count instead of admitting it.
    v=EchoAudioVerifier();source=voice(1);v.render(pcm(source),16000)
    assert v.decide(pcm(voice(4,seconds=.32)*.9),16000,speech=True) is None
    assert v.decide(pcm(source[21120:26240]*.4),16000,speech=True) is False
    assert v.decide(pcm(voice(5,seconds=.32)*.9),16000,speech=True) is None
    assert not v.human and v.admitted==0

def test_reflected_echo_at_a_word_boundary_is_not_mistaken_for_a_caller():
    v=EchoAudioVerifier();source=voice(1);source[18560:]=0
    v.render(pcm(source),16000)
    kernel=np.zeros(481);kernel[0]=.42;kernel[80]=.13;kernel[240]=-.035;kernel[480]=.018
    room=np.convolve(source,kernel,mode='full')[:len(source)]
    room+=np.random.default_rng(9).normal(0,.00015,len(room))
    # Speech ends halfway through the window. Train/validation must both see
    # voiced audio rather than judging the whole match by the quiet second half.
    candidate=room[16000:21120]
    assert not v.decide(pcm(candidate),16000,speech=True)
    assert v.verdict=='echo'

def test_reference_is_bounded_and_idle_silence_does_not_keep_verification_active():
    now=[10.];v=EchoAudioVerifier(clock=lambda:now[0]);v.render(pcm(np.zeros(16000)),16000);assert not v.watching
    v.render(pcm(voice(1,seconds=10)),16000);assert len(v.reference)<=4*v.rate
    now[0]+=2;v.render(pcm(np.zeros(16000)),16000);assert not v.watching
    v.clear();assert len(v.reference)==0

@pytest.mark.asyncio
async def test_provisional_audio_cannot_interrupt_on_a_different_stt_word_and_user_audio_is_replayed_once():
    gate=PlaybackGate(barge_in=True);gate.observe(BotStartedSpeakingFrame());gate.remember_spoken('Çikolata')
    source=voice(1);gate.acoustic.render(pcm(source),16000)
    guard=PlaybackInputGuard(gate);sent=[]
    async def push(frame,direction):sent.append(frame)
    guard.push_frame=push
    # The output-reference layer rejects the acoustic echo even when ASR would
    # turn the word into "çiçek"; no user-start signal is admitted during review.
    echo=source[16000:21120]*.4
    for chunk in np.array_split(echo,16):
        await guard.verify_audio(InputAudioRawFrame(audio=pcm(chunk),sample_rate=16000,num_channels=1),FrameDirection.DOWNSTREAM)
    assert not gate.accepts_transcript('çiçek',final=True)
    assert all(not any(f.audio) for f in sent)
    assert guard.pending_seconds<=.12+1e-6
    sent.clear();human=voice(4,seconds=.96)
    for chunk in np.array_split(human,48):
        frame=InputAudioRawFrame(audio=pcm(chunk),sample_rate=16000,num_channels=1)
        if not await guard.verify_audio(frame,FrameDirection.DOWNSTREAM):sent.append(frame)
    assert gate.acoustic.human
    assert gate.accepts_transcript('Çikolata',final=True),'A real user may repeat the assistant’s own word'
    gate.remember_spoken(' sever misin diye sordum')
    assert not gate.accepts_transcript('sever misin diye',final=True),'Three words of the reply are its echo, even after a caller was heard'
    assert gate.accepts_transcript('dur bir saniye',final=True)
    # Real call, 7 Dec 2026: the reply "İyiyim, teşekkür ederim. Sen nasılsın?"
    # came back from the loudspeaker as "Teşekkür ederim." and cut the reply.
    gate.spoken_words.clear();gate.spoken_text='';gate.remember_spoken('İyiyim, teşekkür ederim. Sen nasılsın?')
    assert not gate.accepts_transcript('Teşekkür ederim.',final=True),'Two words exactly as the reply says them are its echo'
    assert not gate.accepts_transcript('sen nasılsın',final=True)
    assert gate.accepts_transcript('Teşekkür',final=True),'One repeated word is still the caller'
    assert gate.accepts_transcript('ederim teşekkür',final=True),'Not in the reply’s order'
    assert gate.accepts_transcript('bekle bir dakika',final=True)
    nonzero=[f.audio for f in sent if any(f.audio)]
    assert b''.join(nonzero).endswith(pcm(human)),'Held first syllables must be replayed, not truncated'
    guard.clear_pending()

@pytest.mark.asyncio
async def test_output_probe_uses_sent_pcm_and_background_stays_noninterruptible():
    foreground=[True];gate=PlaybackGate(barge_in=True,foreground=lambda:foreground[0]);probe=PlaybackOutputProbe(gate)
    async def push(*args):pass
    probe.push_frame=push
    await probe.process_frame(OutputAudioRawFrame(audio=pcm(voice(1,seconds=.32)),sample_rate=16000,num_channels=1),FrameDirection.DOWNSTREAM)
    assert gate.acoustic.watching
    gate.acoustic.human=True;gate.observe(BotStartedSpeakingFrame());foreground[0]=False
    assert not gate.accepts_transcript('Stop now',final=True)
