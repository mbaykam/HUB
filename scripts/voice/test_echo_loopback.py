"""The assistant's own voice, played by a phone loudspeaker, back into the call.

A simulation: local synthetic speech (invented sentences), a small speaker driven
hard, a room, an adaptive echo canceller with its leftovers, and network delay.
It is not a real phone. It needs the installed local voice and is skipped without it.
Run it alone to see the numbers: python scripts/voice/test_echo_loopback.py
"""
import asyncio
import sys
from pathlib import Path
import numpy as np
import pytest
import soxr
sys.path.insert(0, str(Path(__file__).resolve().parents[2] / 'packages/harness-overlay/voice'))
from playback_guard import PlaybackGate, PlaybackInputGuard
from pipecat.audio.vad import silero
from pipecat.audio.vad.silero import SileroVADAnalyzer
from pipecat.audio.vad.vad_analyzer import VADParams
from pipecat.frames.frames import BotStartedSpeakingFrame, InputAudioRawFrame
from pipecat.processors.frame_processor import FrameDirection

R=16000
def fftconvolve(a,b):
    n=len(a)+len(b)-1;m=1<<n.bit_length();return np.fft.irfft(np.fft.rfft(a,m)*np.fft.rfft(b,m),m)[:n]
def band(x,lo,hi):
    f=np.fft.rfftfreq(len(x),1/R);g=1/np.sqrt((1+(lo/np.maximum(f,1))**8)*(1+(f/hi)**8));return np.fft.irfft(np.fft.rfft(x)*g,len(x))
def loudspeaker(x,drive=3.):
    y=band(x,280,7000)
    y=np.tanh(drive*y+.15*y*y*drive**2)/drive          # small speaker driven hard
    return y
def room(seed,rt=.22,taps=3200):
    r=np.random.default_rng(seed);h=r.normal(size=taps)*np.exp(-np.arange(taps)/(rt*R/6.9))
    h[:8]=0;h[8]=3.;h[8:]/=np.sqrt((h[8:]**2).sum());return h.astype(np.float32)
def canceller(mic,far,mu=.35,block=256,parts=5,frozen=False):
    """Partitioned frequency-domain NLMS (what a phone does first)."""
    N=2*block;W=np.zeros((parts,block+1),complex);X=np.zeros_like(W);P=np.ones(block+1)*1e-3
    e=np.zeros_like(mic);est=np.zeros_like(mic);prev=np.zeros(block)
    for i in range(0,len(mic)-block+1,block):
        f=far[i:i+block];X=np.roll(X,1,0);X[0]=np.fft.rfft(np.concatenate((prev,f)));prev=f
        y=np.fft.irfft((W*X).sum(0))[block:];err=mic[i:i+block]-y;e[i:i+block]=err;est[i:i+block]=y
        P=.9*P+.1*(abs(X)**2).sum(0)
        E=np.fft.rfft(np.concatenate((np.zeros(block),err)))
        G=mu*np.conj(X)*E/(P+1e-3)
        g=np.fft.irfft(G,axis=1);g[:,block:]=0;W+=np.fft.rfft(g,axis=1)
    return e,est
def suppressor(e,est,seed,over=2.,floor=.06):
    """Non-linear residual suppression: gates tiles, leaves musical leftovers."""
    r=np.random.default_rng(seed);n=512;h=128;w=np.hanning(n+1)[:-1];out=np.zeros(len(e)+n);norm=np.zeros(len(e)+n);G0=None
    for i in range(0,len(e)-n,h):
        E=np.fft.rfft(w*e[i:i+n]);Y=np.fft.rfft(w*est[i:i+n])
        jitter=np.exp(r.normal(0,.5,len(E)))
        g=np.clip(1-over*jitter*.35*abs(Y)**2/(abs(E)**2+1e-9),floor,1)
        G0=g if G0 is None else np.where(g<G0,.5*G0+.5*g,.8*G0+.2*g)
        out[i:i+n]+=w*np.fft.irfft(E*G0);norm[i:i+n]+=w*w
    return (out/np.maximum(norm,.1))[:len(e)]
def phone(far,near=None,*,seed=1,delay=.28,echo=.9,cancel=True,converge=0.,drive=3.,agc=1.,noise=.0008,over=2.,mu=.35):
    """far: PCM as sent. near: the person, aligned with far. Returns the mic as HUB hears it."""
    n=len(far);near=np.zeros(n) if near is None else near[:n]
    d=int(delay*R)                                      # network + jitter buffers, both ways
    warm=np.tile(far,1+int(converge*R)//max(1,n))[:int(converge*R)] if converge else far[:0]
    f=np.concatenate((warm,far));s=loudspeaker(f,drive)
    ec=fftconvolve(s,room(seed))[:len(f)]*echo
    mic=ec+np.concatenate((np.zeros(len(warm)),near))+np.random.default_rng(seed+9).normal(0,noise,len(f))
    if cancel:
        e,est=canceller(mic,f,mu=mu);mic=suppressor(e,est,seed+3,over=over)
    mic=mic[len(warm):]*agc
    return np.concatenate((np.random.default_rng(seed+5).normal(0,noise,d),mic))[:n+d].astype(np.float32)


REPLIES = [('tr', "İyiyim, teşekkür ederim. Sen nasılsın? Bugün takviminde üç toplantı var, ilki saat onda başlıyor."),
           ('tr', "Notlarına baktım. Bisikletin arka freni için yeni balata almışsın, ama henüz takmamışsın."),
           ('en', "Yes, I can see your screen. You are in the settings page and the switch at the top is turned off."),
           ('en', "The research is finished. I compared three printers, and the second one is quieter.")]
CALLER = [('tr', "Dur bir saniye."), ('tr', "Hayır, onu demedim, başka bir şey soracağım."),
          ('en', "Wait, that is not what I meant."), ('en', "Can you check the second one again please?")]
PHONES = {'no canceller': dict(cancel=False), 'weak canceller': dict(cancel=False, echo=.05, agc=2.),
          'first reply of a call': dict(agc=2.), 'slow canceller': dict(mu=.05, over=1., agc=2.),
          'loud and distorted': dict(converge=3, drive=8, echo=2., agc=2.), 'settled': dict(converge=6, agc=2.)}


def pcm(x): return (np.clip(x, -1, 1) * 32767).astype('<i2').tobytes()


@pytest.fixture(scope='module')
def speech():
    try:
        from speech_settings import supertonic_path
        supertonic_path()
        from supertonic_tts import SupertonicSynthesizer
    except Exception:
        pytest.skip('The local voice is not installed')
    return synthesize(SupertonicSynthesizer)


def synthesize(engine):
    def say(voice, language, text):
        audio, rate = engine({'voice': voice, 'language': language, 'steps': 4}).synthesize(text, language)
        return soxr.resample(np.frombuffer(audio, '<i2').astype(np.float32) / 32768, rate, R).astype(np.float32)
    # The voice draws random numbers; the same ones each time make this a test.
    np.random.seed(7)
    return {'replies': [say('F1', *item) * .8 for item in REPLIES], 'caller': [say('M4', *item) * .35 for item in CALLER]}


class SimulatedTime:
    """The detector clears its memory every five seconds. The sound here plays
    faster than real time, so it must go by the sound, not by the computer."""
    def __init__(self): self.now = 100.
    def time(self): return self.now


async def call(vad, reply, microphone, question):
    """Seconds at which microphone sound was let through while the reply played."""
    now = [silero.time.now]
    gate = PlaybackGate(barge_in=True, clock=lambda: now[0])
    guard = PlaybackInputGuard(gate, speech_vad=vad)
    sent = []
    async def push(frame, _direction): sent.append(any(frame.audio))
    guard.push_frame = push
    async def listen(sound):
        before = len(sent); silero.time.now = now[0]
        frame = InputAudioRawFrame(audio=pcm(sound), sample_rate=R, num_channels=1)
        if not await guard.verify_audio(frame, FrameDirection.DOWNSTREAM): await push(frame, None)
        return any(sent[before:])
    for i in range(0, len(question) - 320, 320):
        await listen(question[i:i + 320]); now[0] += .02
    now[0] += 2
    gate.begin_reply(1); gate.observe(BotStartedSpeakingFrame())
    let_through = []
    for i in range(0, len(microphone) - 320, 320):
        if i < len(reply): gate.acoustic.render(pcm(reply[i:i + 320]), R)
        now[0] += .02
        if await listen(microphone[i:i + 320]) and gate.acoustic.watching: let_through.append(i / R)
    return let_through


async def measure(speech, name):
    settings = PHONES[name]
    silero.time = SimulatedTime()
    vad = SileroVADAnalyzer(params=VADParams(confidence=.6, start_secs=.12, stop_secs=.2, min_volume=0.0))
    vad.set_sample_rate(R)
    leaked = 0; delays = []
    for i, reply in enumerate(speech['replies']):
        delay = .18 + .07 * i
        question = speech['caller'][i] * settings.get('agc', 1.)
        leaked += bool(await call(vad, reply, phone(reply, seed=i, delay=delay, **settings), question))
        start = 2.5
        near = np.zeros(len(reply)); voice = speech['caller'][3 - i]
        at = int(start * R); near[at:at + len(voice)] = voice[:len(near) - at]
        heard = [t for t in await call(vad, reply, phone(reply, near, seed=i, delay=delay, **settings), question) if t >= start + delay]
        if heard and heard[0] < start + delay + len(voice) / R + .5: delays.append(heard[0] - start - delay)
    return leaked, delays


@pytest.mark.asyncio
@pytest.mark.parametrize('name', list(PHONES))
async def test_the_assistant_never_hears_itself_and_a_caller_still_gets_through(speech, name):
    leaked, delays = await measure(speech, name)
    # Over 24 replies in six voices 7 got past this first check on the loud and
    # distorted phone and 3 with the slow canceller, both far worse than an iPhone;
    # none on the others. The words behind it are checked too, not in this test.
    # A detector that never clears its memory lets none through on the loud phone,
    # but then 2 of 24 callers were not heard, so it stays as it is.
    allowed = {'loud and distorted': 2, 'slow canceller': 1}.get(name, 0)
    assert leaked <= allowed, f'{leaked} of {len(REPLIES)} replies came back as a caller'
    # With no canceller at all the loudspeaker is far louder than the person.
    if name != 'no canceller':
        assert len(delays) == len(REPLIES), 'Interrupting by talking must keep working'
        assert max(delays) < 1.3


if __name__ == '__main__':
    from loguru import logger
    logger.remove()
    from supertonic_tts import SupertonicSynthesizer
    corpus = synthesize(SupertonicSynthesizer)
    for name in PHONES:
        leaked, delays = asyncio.run(measure(corpus, name))
        print(f'{name:24} own voice let through {leaked}/{len(REPLIES)}   caller heard {len(delays)}/{len(REPLIES)}   after {np.median(delays) if delays else 0:.2f} s')
