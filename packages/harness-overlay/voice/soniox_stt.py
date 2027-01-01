"""Soniox foreground STT; bounded offline keyword spotting in Background.

Closing a paid stream is a mode barrier: stale results cannot wake or act, and
no keepalive, capture or handshake runs while waiting for the local keyword.
"""
import asyncio
import json
import re
import time
from pipecat.frames.frames import (TranscriptionFrame, InterimTranscriptionFrame, ErrorFrame, STTMuteFrame,
    ProposedUserStartedSpeakingFrame, ProposedUserStoppedSpeakingFrame, TTSSpeakFrame,
    VADUserStartedSpeakingFrame, VADUserStoppedSpeakingFrame)
from pipecat.services.stt_service import STTService
from pipecat.services.settings import STTSettings
from pipecat.transcriptions.language import Language
from pipecat.utils.time import time_now_iso8601
from wake_word import LocalWakeDetector
from voice_attention import normalized_words, sleep_request

SONIOX_URL = 'wss://stt-rt.soniox.com/transcribe-websocket'


def soniox_config(language, names=(), *, agent_text=False):
    config = {'model':'stt-rt-v6', 'audio_format':'pcm_s16le', 'sample_rate':16000,
              'num_channels':1, 'enable_language_identification':True,
              'enable_endpoint_detection':True, 'endpoint_latency_adjustment_level':0,
              'endpoint_sensitivity':-0.3,
              'max_endpoint_delay_ms':2000}
    # Names it should spell as written, such as the assistant's own.
    context = {'general':[{'key':'setting','value':'Spoken conversation with a personal assistant'}]}
    if names: context['terms'] = list(names)
    config['context'] = context
    if agent_text: config['enable_agent_text_input'] = True
    if language != 'auto':
        config['language_hints'] = ['en','tr'] if language == 'en-tr' else [language]
        config['language_hints_strict'] = True
    return config


def spoken_pieces(text):
    """Whole sentences, so a continued reply starts speaking at once."""
    return [piece.strip() for piece in re.split(r'(?<=[.!?…])\s+', text) if re.search(r'\w', piece)]


class SonioxWakeSTTService(STTService):
    # Sound that stopped a reply but brought no words in this time was no caller.
    false_alarm_seconds = 2.5
    # A network dip: try again this often before giving up on listening.
    max_dips = 6

    def __init__(self, speech, *, api_key, attention, health, playback_gate,
                 connector=None, wake=None, endpoint_settle_seconds=.35, **kwargs):
        if not isinstance(api_key,str) or not 16 <= len(api_key) <= 512 or any(c.isspace() for c in api_key):
            raise ValueError('Connect Soniox in Settings → Speech before starting a call')
        super().__init__(settings=STTSettings(model='stt-rt-v6',language=None),
                         sample_rate=16000, ttfs_p99_latency=1.5, **kwargs)
        self._api_key, self.speech = api_key, speech
        self.attention, self.health, self.gate = attention, health, playback_gate
        self.connector, self.wake = connector, wake or LocalWakeDetector(attention.settings['wakePhrases'])
        self.socket = None
        self.receiver = self.monitor = None
        self.lock = asyncio.Lock()
        self.generation = 0
        self.tokens = []
        self.language_code = None
        self.language_counts = {}
        self.turn_open = False
        self.wake_pending = False
        self.preroll = bytearray()
        self.closed = False
        # The user agreed that the words HUB says aloud in a call go along, so
        # that short answers and names from them are heard correctly.
        self.agent_text = True
        self.telling = False
        self.cloud_started = None
        self.cloud_seconds = 0.0
        self.mode = attention.mode
        self.echo_generation = playback_gate.generation
        # A provider endpoint can precede the caller's last word. Local VAD is
        # only a veto: it never finalizes unconfirmed words or forces an endpoint.
        self.vad_speaking = False
        self.vad_stopped_at = 0.0
        self.endpoint_settle_seconds = endpoint_settle_seconds
        # Words that end without a full stop are often a pause to think.
        self.unfinished_settle_seconds = endpoint_settle_seconds*2.6
        self.endpoint_task = None
        self.endpoint_pending = False
        # Told the words when they are most likely complete, before it is sure.
        self.on_almost_done = None
        self.cut_reply = False
        self.heard_at = 0.0
        self.dips = 0
        self.retry_at = 0.0
        health.recognition_source = 'soniox'
        health.preview_ready = True

    @property
    def supports_ttfs(self): return False

    async def _turn_started(self):
        if not self.turn_open:
            self.turn_open=True
            self.cut_reply=self.gate.blocked
            await self.broadcast_frame(ProposedUserStartedSpeakingFrame)

    async def _turn_stopped(self):
        if self.turn_open:
            self.turn_open=False
            await self.broadcast_frame(ProposedUserStoppedSpeakingFrame)

    async def _false_alarm(self):
        """Nobody spoke after all: go on with the reply from the clause it was in."""
        await self._turn_stopped()
        cut, self.cut_reply = self.cut_reply, False
        text = self.gate.take_unspoken() if cut and self.attention.mode == 'active' else ''
        if not text: return
        self.gate.begin_spoken()
        self.health.resumed_replies += 1
        for piece in spoken_pieces(text):
            await self.push_frame(TTSSpeakFrame(piece))

    async def _check_false_alarm(self):
        if (self.turn_open and self.cut_reply and not self.tokens and not self.endpoint_pending
                and not self.vad_speaking and time.perf_counter()-self.heard_at >= self.false_alarm_seconds):
            self.health.partial_text = ''
            await self._false_alarm()

    async def start(self, frame):
        await super().start(frame)
        self.monitor = asyncio.create_task(self._watch_mode())

    async def _watch_mode(self):
        while not self.closed:
            await asyncio.sleep(.2)
            async with self.lock:
                await self._sync_mode()
                await self._check_false_alarm()

    async def _sync_mode(self):
        h = self.health
        self.attention.tick(h.model_active or h.bot_speaking or h.synthesizing
                            or h.user_speaking or self.gate.blocked)
        if self.mode != self.attention.mode:
            self.mode = self.attention.mode
            await self._disconnect()
            self.wake.reset()
            self.preroll.clear()
            self.health.partial_text = ''
            self.health.user_speaking = False
        self._meter()

    async def set_attention(self, mode):
        async with self.lock:
            self.attention.set_mode(mode)
            await self._sync_mode()

    def _meter(self):
        elapsed = time.monotonic()-self.cloud_started if self.cloud_started is not None else 0
        self.health.cloud_recognition = {'connected':self.socket is not None,
            'seconds':round(self.cloud_seconds+elapsed,1), 'backgroundEngine':'local-keyword',
            'spokenWords':self.agent_text}

    async def _disconnect(self):
        self.generation += 1
        await self._cancel_endpoint()
        self.vad_speaking = False
        if self.health.stage == 'transcribing': self.health.stage = 'listening'
        socket, self.socket = self.socket, None
        receiver, self.receiver = self.receiver, None
        self.tokens.clear()
        self.language_code = None
        self.language_counts.clear()
        await self._turn_stopped()
        self.wake_pending = False
        if self.cloud_started is not None:
            self.cloud_seconds += time.monotonic()-self.cloud_started
            self.cloud_started = None
        if receiver and receiver is not asyncio.current_task():
            receiver.cancel()
            await asyncio.gather(receiver, return_exceptions=True)
        if socket:
            # Closing, rather than pausing a paid stream, stops its duration meter.
            await socket.close()
        self._meter()

    async def _connect(self):
        if self.socket is not None: return
        if self.closed or self.attention.mode != 'active' or self._muted: return
        if self.connector is None:
            from websockets.asyncio.client import connect
            connector = connect
        else: connector = self.connector
        socket = await connector(SONIOX_URL,
            additional_headers={'Authorization':'Bearer '+self._api_key},
            open_timeout=5, close_timeout=2, max_size=128000, max_queue=8,
            proxy=None, ping_interval=10, ping_timeout=10)
        try: await socket.send(json.dumps(soniox_config(self.speech.get('language','auto'), self.attention.settings['wakePhrases'],
                                                       agent_text=self.agent_text)))
        except BaseException:
            await socket.close()
            raise
        self.socket = socket
        self.telling = False
        self.cloud_started = time.monotonic()
        self.generation += 1
        self.receiver = asyncio.create_task(self._receive(socket,self.generation))
        self._meter()

    async def _tell(self):
        """Words that are about to be heard, and where the reply ended."""
        if not self.agent_text or self.socket is None: return
        for text in self.gate.about_to_say():
            for start in range(0,len(text),400):
                piece = text[start:start+400]
                await self.socket.send(json.dumps({'type':'agent_text','text':piece+(' ' if start+400>=len(text) else '')}))
            self.telling = True
        if self.telling and self.gate.reply_over:
            self.telling = False
            await self.socket.send(json.dumps({'type':'agent_text','text':'','end_of_segment':True}))

    async def _failed(self, code='connection'):
        await self._disconnect()
        if code == 'connection' and self.attention.mode == 'active' and not self.closed and self.dips < self.max_dips:
            # Keep listening: sound waits here and is sent once it is back.
            self.dips += 1
            self.retry_at = time.monotonic()+min(4,.25*2**self.dips)
            return
        self.dips = 0
        self.attention.set_mode('background')
        self.mode = 'background'
        self.preroll.clear()
        self.wake.reset()
        self.health.partial_text = ''
        self.health.user_speaking = False
        # Never put provider bodies, keys, or user audio in an error/log.
        message = ('Soniox balance or access is unavailable. Check Settings → Speech, then press Resume.'
                   if code in ('balance','access') else
                   'Speech connection was lost. Local wake listening is active; press Resume to retry.')
        await self.push_frame(ErrorFrame(message))

    async def _receive(self, socket, generation):
        try:
            async for raw in socket:
                value = json.loads(raw)
                # Serialize result admission with pause/mute/close. Once their
                # barrier returns, an older reader cannot publish another word.
                async with self.lock:
                    if generation != self.generation or self.attention.mode != 'active': return
                    if self.agent_text and str(value.get('error_code'))=='400':
                        # Listening matters more than the extra words: go on without them.
                        self.agent_text = False
                        raise ConnectionError('Spoken words were not accepted')
                    if value.get('error_code') or value.get('error_type'):
                        raise PermissionError('Speech service unavailable')
                    if self.gate.input_blocked:
                        await self._cancel_endpoint()
                        self.tokens.clear();self.language_counts.clear()
                        self.health.partial_text = ''
                        await self._turn_stopped()
                        continue
                    self.dips = 0
                    await self._receive_tokens(value)
                    if value.get('finished'): raise ConnectionError('Recognition stream ended')
            await self._remote_failed(socket,generation)
        except asyncio.CancelledError: raise
        except PermissionError:
            await self._remote_failed(socket,generation,'access')
        except Exception:
            await self._remote_failed(socket,generation)

    async def _receive_tokens(self, value):
        partial = []
        for token in value.get('tokens',[]):
            if token.get('translation_status') == 'translation': continue
            text = token.get('text','')
            if text == '<end>' and token.get('is_final'):
                self.health.endpoint_events += 1
                self.endpoint_pending = bool(self.tokens)
                self.health.endpoint_pending = self.endpoint_pending
                if self.endpoint_pending and self.vad_speaking:
                    self.health.endpoint_vad_deferrals += 1
                continue
            if not isinstance(text,str): continue
            if text.startswith('<') and text.endswith('>'): continue
            if text.strip() and self.endpoint_pending:
                # A continued segment belongs to the still-open caller turn.
                # Keep its confirmed prefix and wait for the NEW final endpoint.
                self.health.endpoint_continuations += 1
                await self._cancel_endpoint()
                # The first token of a new segment need not carry the preceding
                # segment's space. Keep words separate across the semantic split.
                if self.tokens and not self.tokens[-1][-1:].isspace() and text[0].isalnum():
                    self.tokens.append(' ')
            if token.get('is_final'):
                self.tokens.append(text)
                if token.get('language'):
                    code=token['language']
                    self.language_counts[code]=self.language_counts.get(code,0)+len(text.strip())
            else: partial.append(text)
        if sum(map(len,self.tokens)) > 12000: raise ValueError('Recognition turn exceeded its bound')
        if self.endpoint_pending and self.endpoint_task is None:
            self.health.stage = 'transcribing'
            self.endpoint_task = asyncio.create_task(self._settle_endpoint(self.generation))
        draft = ' '.join(''.join(self.tokens+partial).split())
        if draft:
            self.heard_at = time.perf_counter()
            if not self.gate.accepts_transcript(draft):
                self.health.partial_text = ''
                return
            await self._turn_started()
            self.health.partial_text = draft[-2000:]
            self.health.partial_at = time.perf_counter()
            await self.push_frame(InterimTranscriptionFrame(draft,self._user_id,time_now_iso8601()))

    async def _cancel_endpoint(self):
        task, self.endpoint_task = self.endpoint_task, None
        self.endpoint_pending = False
        self.health.endpoint_pending = False
        if task and task is not asyncio.current_task():
            task.cancel()
            await asyncio.gather(task,return_exceptions=True)

    async def _settle_endpoint(self, generation):
        try:
            # Let a just-arriving VAD start or next Soniox segment veto an early
            # semantic split: 350 ms after a whole sentence, 900 ms after a pause.
            finished = ''.join(self.tokens).rstrip()[-1:] in tuple('.?!…')
            if self.on_almost_done and self.attention.mode == 'active':
                self.on_almost_done(' '.join(''.join(self.tokens).split()))
            await asyncio.sleep(self.endpoint_settle_seconds if finished else self.unfinished_settle_seconds)
            while True:
                async with self.lock:
                    if (generation != self.generation or not self.endpoint_pending or
                        self.closed or self._muted or self.attention.mode != 'active'):
                        return
                    if not self.vad_speaking and time.perf_counter()-self.vad_stopped_at >= .1:
                        await self._publish_endpoint()
                        return
                await asyncio.sleep(.025)
        finally:
            if self.endpoint_task is asyncio.current_task():
                self.endpoint_task = None

    async def _publish_endpoint(self):
        text = ' '.join(''.join(self.tokens).split())
        self.tokens.clear()
        self.endpoint_pending = False
        self.health.endpoint_pending = False
        self.health.partial_text = ''
        if self.health.stage == 'transcribing': self.health.stage = 'listening'
        if not text or not self.gate.accepts_transcript(text, final=True):
            self.language_counts.clear()
            await self._false_alarm()
            return
        self.language_code=max(self.language_counts,key=self.language_counts.get) if self.language_counts else None
        language = Language.TR if self.language_code=='tr' else Language.EN if self.language_code=='en' else None
        self.language_counts.clear()
        self.health.recognition_language = self.language_code
        words=normalized_words(text)
        wake_only=self.wake_pending and any(words==normalized_words(p) or any(words==[hello,*normalized_words(p)] for hello in ('hey','hi','hello','merhaba','selam')) for p in self.attention.settings['wakePhrases'])
        self.wake_pending=False
        if wake_only:
            await self._turn_stopped()
            await self.push_frame(TTSSpeakFrame('Dinliyorum.' if self.language_code=='tr' else "I'm listening."))
        elif sleep_request(text, self.attention.settings['wakePhrases']):
            # "That's all" / "bu kadar": back to waiting for the wake phrase. The
            # mode watcher closes the paid stream on its next pass.
            await self._turn_stopped()
            self.attention.set_mode('background')
            phrase = self.attention.settings['wakePhrases'][0]
            await self.push_frame(TTSSpeakFrame(f'Tamam. Bana ihtiyacın olunca {phrase} de.' if self.language_code=='tr'
                                                else f'Okay. Say {phrase} when you need me.'))
        else:
            await self._turn_started()
            self.cut_reply = False
            self.gate.unspoken = ''
            await self.push_frame(TranscriptionFrame(text,self._user_id,time_now_iso8601(),language,finalized=True))
            await self._turn_stopped()

    async def _remote_failed(self,socket,generation,code='connection'):
        async with self.lock:
            if self.socket is socket and generation==self.generation and not self.closed:
                await self._failed(code)

    async def run_stt(self, audio):
        async with self.lock:
            await self._sync_mode()
            if self.closed or self._muted: return
            if self.gate.input_blocked:
                await self._cancel_endpoint()
                self.preroll.clear()
                self.tokens.clear()
                self.wake.reset()
                if self.socket:
                    try: await self.socket.send(bytes(len(audio)))
                    except Exception: await self._failed()
                return
            if self.gate.generation != self.echo_generation:
                self.echo_generation = self.gate.generation
                self.preroll.clear()
                if self.gate.input_blocked:
                    self.tokens.clear()
                self.wake.reset()
            try:
                if self.attention.mode == 'background':
                    self.preroll.extend(audio)
                    del self.preroll[:-96000]  # At most 3 seconds, RAM only.
                    phrase = await asyncio.to_thread(self.wake.feed,audio)
                    if not phrase: return
                    self.attention.set_mode('active')
                    self.attention.wakes += 1
                    self.mode = 'active'
                    # Wake plus the start of a same-breath command goes once:
                    # only the waking utterance, not nearby talk before it.
                    await self._connect()
                    self.wake_pending = True
                    take = getattr(self.wake, 'take_utterance', None)
                    utterance = take() if take else b''
                    await self.socket.send(utterance or bytes(self.preroll))
                    self.preroll.clear()
                else:
                    # Roll a long foreground stream between utterances, before
                    # the provider's five-hour cap. The native call/context stays.
                    if self.cloud_started is not None and time.monotonic()-self.cloud_started>=17400 and not self.turn_open:
                        await self._disconnect()
                    if self.dips:
                        self.preroll.extend(audio)
                        del self.preroll[:-320000]  # At most 10 seconds, RAM only.
                        if time.monotonic() < self.retry_at: return
                        await self._connect()
                        await self.socket.send(bytes(self.preroll))
                        self.preroll.clear()
                        return
                    await self._connect()
                    await self._tell()
                    await self.socket.send(audio)
            except Exception: await self._failed()
        if False: yield None  # STTService consumes an async generator.

    async def process_frame(self, frame, direction):
        if isinstance(frame,VADUserStartedSpeakingFrame):
            self.vad_speaking = True
        elif isinstance(frame,VADUserStoppedSpeakingFrame):
            self.vad_speaking = False
            self.vad_stopped_at = time.perf_counter()
        if isinstance(frame,STTMuteFrame) and frame.mute:
            async with self.lock:
                await self._disconnect()
                self.preroll.clear()
                self.wake.reset()
        await super().process_frame(frame,direction)

    async def _close(self):
        self.closed = True
        if self.monitor:
            self.monitor.cancel()
            await asyncio.gather(self.monitor,return_exceptions=True)
            self.monitor = None
        async with self.lock:
            await self._disconnect()
            self.preroll.clear()
            self.wake.reset()
            self._api_key = ''

    async def stop(self, frame):
        await self._close()
        await super().stop(frame)

    async def cancel(self, frame):
        await self._close()
        await super().cancel(frame)

    async def cleanup(self):
        await self._close()
        await super().cleanup()

