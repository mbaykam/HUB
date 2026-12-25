"""Is the microphone hearing a person, or the assistant's own loudspeaker?

Decides from sound alone, in RAM: no speech recognition, no words, no storage.
Echo is often misheard as other words, so comparing words cannot catch it.

Three independent kinds of evidence, because a phone changes its own echo:
1. An exact copy of the played audio (delay, gain, room): `echo_score`.
2. The same rhythm of loud and quiet across the speech bands at a delay a call
   can have: `pattern_score`. This survives the distortion of a small speaker
   and most of what a phone's echo canceller leaves behind, which 1 does not.
3. Loudness against the caller's own voice earlier in this call. What a phone
   leaves of its echo is much quieter than the person holding it.

It is not biometric speaker identification: any other voice counts as a caller.
"""
import time
from collections import deque
import numpy as np

HOP = 80      # 10 ms at the 8 kHz analysis rate
FRAME = 256
BANDS = 16


def _band_matrix(rate):
    edges = np.geomspace(250, rate / 2 - 150, BANDS + 1)
    bins = np.fft.rfftfreq(FRAME, 1 / rate)
    return np.array([(bins >= low) & (bins < high) for low, high in zip(edges, edges[1:])], dtype=np.float32)


class BandTrack:
    """The last seconds of one sound as energy per band every 10 ms."""
    rate = 8000

    def __init__(self, seconds):
        self.keep = int(seconds * self.rate / HOP)
        self.matrix = _band_matrix(self.rate)
        self.window = np.hanning(FRAME).astype(np.float32)
        self.clear()

    def clear(self):
        self.tail = np.zeros(FRAME - HOP, dtype=np.float32)
        self.rows = np.zeros((0, BANDS), dtype=np.float32)

    def add(self, audio):
        audio = np.concatenate((self.tail, audio))
        count = (len(audio) - FRAME) // HOP + 1
        if count > 0:
            index = np.arange(FRAME)[None] + HOP * np.arange(count)[:, None]
            spectrum = np.abs(np.fft.rfft(audio[index] * self.window, axis=1)) ** 2
            # A soft power keeps quiet sounds in the pattern without letting
            # noise count as much as speech.
            rows = (spectrum @ self.matrix.T / FRAME + 1e-8) ** .3
            self.rows = np.concatenate((self.rows, rows.astype(np.float32)))[-self.keep:]
            audio = audio[count * HOP:]
        self.tail = audio

    def silence(self, seconds):
        self.add(np.zeros(int(min(seconds, self.keep * HOP / self.rate) * self.rate), dtype=np.float32))


class EchoAudioVerifier:
    rate = 4000
    window_seconds = .32
    # A person must look like one in this many windows in a row.
    required_windows = 2
    # One more when the voice is not clearly the caller's: a reply that slips
    # through once rarely does so three times in a row.
    required_windows_unsure = 3
    # Sound can return this long after it was handed to playback: network both
    # ways, jitter buffers and the room.
    max_lag_seconds = 1.5
    pattern_frames = 64
    # Measured with scripts/voice/test_echo_loopback.py: another voice stays
    # below .6 over a whole window, a returned reply lies above .7.
    pattern_echo = .66
    # Quieter than the caller by this much: what a canceller leaves behind.
    quiet_db = 14.

    def __init__(self, clock=time.perf_counter):
        self.clock = clock
        self.reference = np.empty(0, dtype=np.float32)
        self.played = BandTrack(4)
        self.heard = BandTrack(2)
        self.levels = deque(maxlen=100)     # recent microphone loudness, 10 ms steps
        self.caller_levels = deque(maxlen=12)
        self.last_render = float('-inf')
        self.human = False
        self.strong = False
        self.streak = 0
        self.echo_streak = 0
        self.spoke_at = float('-inf')
        self.doubtful = False
        self.verdict = 'idle'
        self.checks = self.rejected = self.admitted = self.revoked = 0
        self.last_pattern = 0.
        self.last_level = None

    def samples(self, pcm, sample_rate, channels=1, rate=None):
        rate = rate or self.rate
        audio = np.frombuffer(pcm, dtype='<i2').astype(np.float32) / 32768
        if channels > 1:
            audio = audio[:len(audio)//channels*channels].reshape(-1,channels).mean(axis=1)
        if sample_rate % rate == 0:
            step = sample_rate//rate
            return audio[:len(audio)//step*step].reshape(-1,step).mean(axis=1)
        if not len(audio): return audio
        return np.interp(np.arange(0,len(audio),sample_rate/rate),np.arange(len(audio)),audio).astype(np.float32)

    def render(self, pcm, sample_rate, channels=1):
        audio = self.samples(pcm,sample_rate,channels)
        if len(audio):
            sounding=bool(np.any(np.abs(audio)>1e-5))
            if not len(self.reference):
                if not sounding:return
                # Capture can initially precede the first delayed render packet.
                self.reference=np.zeros(self.rate//2,dtype=np.float32)
            now=self.clock()
            gap=now-self.last_render-len(audio)/self.rate
            # Silence between replies is not rendered; keep the two clocks level.
            if .1<gap<float('inf'):self.played.silence(gap)
            self.played.add(self.samples(pcm,sample_rate,channels,BandTrack.rate))
            self.reference = np.concatenate((self.reference,audio))[-4*self.rate:]
            if sounding:self.last_render = now

    @property
    def watching(self):
        return len(self.reference) >= 80 and self.clock()-self.last_render <= 1.5

    @property
    def recent(self):
        """Words can still arrive from sound heard while a reply played."""
        return len(self.reference) >= 80 and self.clock()-self.last_render <= 4

    def reset_admission(self):
        self.human = self.strong = self.doubtful = False
        self.spoke_at = float('-inf')
        self.streak = self.echo_streak = 0
        self.verdict = 'checking' if self.watching else 'idle'

    def hear(self, pcm, sample_rate, channels=1):
        """Every microphone frame in order, so its sound keeps its place in time."""
        audio = self.samples(pcm,sample_rate,channels,BandTrack.rate)
        self.heard.add(audio)
        for start in range(0,len(audio)-HOP+1,HOP):
            part=audio[start:start+HOP]
            self.levels.append(10*np.log10(float(part@part)/HOP+1e-10))

    def level(self, seconds):
        """Loudness of the louder parts of the last moments, in dBFS."""
        count=max(1,int(seconds*BandTrack.rate/HOP))
        return float(np.percentile(list(self.levels)[-count:],80)) if self.levels else -100.

    def learn_caller(self, seconds=.32):
        """The caller speaks while nothing plays: remember how loud they are."""
        self.caller_levels.append(self.level(seconds))

    @property
    def caller_level(self):
        return float(np.median(self.caller_levels)) if self.caller_levels else None

    def pattern_score(self, frames=None):
        """Best match of the newest microphone sound with anything just played."""
        size=min(frames or self.pattern_frames,len(self.heard.rows))
        if size<24:return 0.
        # Sound played since the last render packet is silence.
        gap=self.clock()-self.last_render
        rows=self.played.rows
        if .1<gap<4:rows=np.concatenate((rows,np.full((int(gap*BandTrack.rate/HOP),BANDS),1e-8**.3,dtype=np.float32)))
        wanted=size+int(self.max_lag_seconds*BandTrack.rate/HOP)
        rows=rows[-wanted:]
        # Silence before the first sound of a reply: its beginning can match too.
        if len(rows)<wanted:rows=np.concatenate((np.full((wanted-len(rows),BANDS),1e-8**.3,dtype=np.float32),rows))
        mic=self.heard.rows[-size:]
        mic=mic-mic.mean(axis=0)
        energy=float((mic*mic).sum())
        if energy<1e-9:return 0.
        windows=np.lib.stride_tricks.sliding_window_view(rows,size,axis=0)
        windows=windows-windows.mean(axis=2,keepdims=True)
        powers=np.einsum('lbt,lbt->l',windows,windows)
        match=np.einsum('lbt,tb->l',windows,mic)
        # Matching near-silence is no evidence.
        usable=powers>powers.max()*.05
        if powers.max()<1e-9:return 0.
        return max(0.,float((match[usable]/np.sqrt(powers[usable]*energy)).max()))

    def echo_score(self, candidate):
        """Predict held-out time blocks, not just a shared loudness level."""
        y = np.asarray(candidate,dtype=np.float64)
        if len(y)<self.rate*.12 or len(self.reference)<len(y): return 0.0
        y = y-y.mean()
        energy = float(y@y)
        if energy < len(y)*1e-8: return 0.0
        reference = self.reference.astype(np.float64)
        n = 1 << (len(reference)+len(y)-1).bit_length()
        correlation = np.fft.irfft(np.fft.rfft(reference,n)*np.fft.rfft(y[::-1],n),n)[len(y)-1:len(reference)]
        sums = np.concatenate(([0.],np.cumsum(reference)))
        squares = np.concatenate(([0.],np.cumsum(reference*reference)))
        powers = np.maximum(1e-12,squares[len(y):]-squares[:-len(y)]-(sums[len(y):]-sums[:-len(y)])**2/len(y))
        similarities = np.abs(correlation)/np.sqrt(powers*energy)
        lag = int(np.argmax(similarities)); direct = min(1.,float(similarities[lag]))
        if direct >= .95: return direct*direct
        if direct < .4: return 0.0
        # A causal FIR accommodates phase/EQ and early room reflections. Leave
        # 4 ms ahead of the correlation peak for fractional/codec alignment.
        # Alternating 40 ms blocks put speech in both fit and validation sets;
        # splitting in halves would reject a genuine echo whose word ends in
        # the first half and whose second half is mostly microphone noise.
        taps = 96
        if len(reference)<len(y)+taps: return direct*direct
        start = max(0,min(lag-taps+16,len(reference)-len(y)-taps))
        segment = reference[start:start+len(y)+taps-1]
        x = np.lib.stride_tricks.sliding_window_view(segment,taps)
        train = (np.arange(len(y))//160)%2==0
        coefficients = np.linalg.lstsq(x[train],y[train],rcond=1e-4)[0]
        prediction = x@coefficients
        scores=[]
        for part in (train,~train):
            target=y[part];residual=target-prediction[part]
            scores.append(1-float(residual@residual)/max(1e-12,float(target@target)))
        return max(0.,min(1.,min(scores)))

    def looks_like_echo(self, candidate, seconds):
        """One window's evidence, strongest first."""
        self.last_pattern=pattern=self.pattern_score()
        level=self.level(seconds);caller=self.caller_level
        self.last_level=None if caller is None else level-caller
        self.window_strong=caller is not None and level>=caller-8 and pattern<.45
        # A short window matches by chance more often than a full one.
        short=max(0,self.pattern_frames-len(self.heard.rows))/self.pattern_frames
        if self.echo_score(candidate)>=.88 or pattern>=self.pattern_echo+.16*short:return True
        if caller is None:return level<-52
        # The more it follows the reply, the louder it must be to be a person.
        return level<caller-self.quiet_db+30*max(0.,pattern-.4)

    def decide(self, pcm, sample_rate, channels=1, *, speech=True, heard=False):
        """True: a caller. False: echo or silence. None: caller-like, keep listening."""
        self.checks += 1
        if not heard:self.hear(pcm,sample_rate,channels)
        candidate=self.samples(pcm,sample_rate,channels)
        silent=not speech or not len(candidate) or float(np.mean(candidate*candidate))<1e-7
        if not silent and self.looks_like_echo(candidate,len(candidate)/self.rate):
            self.verdict='echo';self.rejected+=1;self.streak=0;return False
        if silent:
            self.verdict='silence';self.streak=0;return False
        self.streak+=1
        if self.streak<(self.required_windows if self.window_strong else self.required_windows_unsure):
            self.verdict='checking';return None
        self.verdict='human';self.human=True;self.strong=self.window_strong
        self.spoke_at=self.clock();self.doubtful=False
        self.admitted+=1;self.streak=self.echo_streak=0;return True

    def recheck(self, pcm, sample_rate, channels=1, *, speech=True):
        """A caller was heard earlier in this reply. Are they still talking?

        One wrong yes must not leave the microphone open for the whole reply.
        """
        candidate=self.samples(pcm,sample_rate,channels)
        silent=not speech or not len(candidate) or float(np.mean(candidate*candidate))<1e-7
        echo=not silent and self.looks_like_echo(candidate,len(candidate)/self.rate)
        if silent or echo:self.echo_streak+=1
        else:
            self.echo_streak=0;self.spoke_at=self.clock()
            self.strong=self.strong or self.window_strong
        if self.echo_streak>=2:
            # Words the caller did say may still be on their way from the
            # recogniser: keep how sure we were, close only the microphone.
            self.revoked+=1;self.doubtful=echo and not self.strong
            self.human=False;self.streak=self.echo_streak=0;self.verdict='checking'
            return False
        return True

    @property
    def spoke_lately(self):
        return self.human or self.clock()-self.spoke_at<=4

    def clear(self):
        self.reference=np.empty(0,dtype=np.float32);self.last_render=float('-inf')
        self.played.clear();self.heard.clear();self.levels.clear();self.caller_levels.clear();self.reset_admission()

    def snapshot(self):
        return {'state':self.verdict if self.watching else 'idle','windowMs':320,
                'checkedWindows':self.checks,'echoWindows':self.rejected,'acceptedWindows':self.admitted,
                'closedAgain':self.revoked,'pattern':round(self.last_pattern,2),
                'level':None if self.last_level is None else round(self.last_level,1)}
