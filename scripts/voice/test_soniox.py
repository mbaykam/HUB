"""Protocol/attention regression fixtures. No provider or real microphone."""
import asyncio
import json
from pathlib import Path
import sys
import unittest

sys.path.insert(0,str(Path(__file__).resolve().parents[2]/'packages/harness-overlay/voice'))
from soniox_stt import SonioxWakeSTTService, soniox_config
from voice_attention import VoiceAttention
from speech_health import SpeechHealth
from playback_guard import PlaybackGate
from pipecat.frames.frames import TranscriptionFrame, InterimTranscriptionFrame, ErrorFrame, TTSSpeakFrame, STTMuteFrame, InputAudioRawFrame, LLMContextFrame, VADUserStartedSpeakingFrame, VADUserStoppedSpeakingFrame
from pipecat.processors.frame_processor import FrameDirection
from wake_word import LocalWakeDetector, wake_prefix
from types import SimpleNamespace


class WakeTests(unittest.TestCase):
    def test_only_a_whole_phrase_at_the_utterance_start_can_wake(self):
        for text in ('Vera, help me.','Hey Vera','Merhaba Vera, yardım et.'):
            self.assertEqual(wake_prefix(text,['Vera']),'Vera')
        for text in ('I spoke to Vera yesterday.','Very good.','veranda','Veraish','Thank you.'):
            self.assertIsNone(wake_prefix(text,['Vera']))
        self.assertEqual(wake_prefix('Hello new assistant, help.',['new assistant']),'new assistant')

    def test_silence_does_not_decode_and_speech_buffers_are_bounded(self):
        import numpy as np
        calls=[];voiced=[False]
        class Model:
            def transcribe(self,audio,**kwargs):
                calls.append(len(audio));self.kwargs=kwargs
                return iter([SimpleNamespace(text='Nearby chatter.',no_speech_prob=.01,avg_logprob=-.2)]),None
        model=Model();wake=LocalWakeDetector(['Vera'],model=model,vad=SimpleNamespace(voice_confidence=lambda _:float(voiced[0])))
        for _ in range(50):self.assertIsNone(wake.feed(bytes(3200)))
        self.assertEqual(calls,[])
        voiced[0]=True;audio=(np.ones(1600,dtype='<i2')*2000).tobytes()
        for _ in range(200):self.assertIsNone(wake.feed(audio))
        self.assertLessEqual(len(calls),5);self.assertLessEqual(max(calls),49000)
        self.assertTrue(wake.exhausted);self.assertFalse(wake.speech)
        self.assertEqual(model.kwargs['temperature'],0.0);self.assertEqual(model.kwargs['max_new_tokens'],24)
        voiced[0]=False
        for _ in range(10):wake.feed(bytes(3200))
        self.assertFalse(wake.exhausted);self.assertFalse(wake.speech)
        wake.reset();self.assertFalse(wake.pending);self.assertFalse(wake.lookback)


class Socket:
    def __init__(self):
        self.queue=asyncio.Queue()
        self.sent=[]
        self.closed=False
    def __aiter__(self): return self
    async def __anext__(self):
        item=await self.queue.get()
        if item is None: raise StopAsyncIteration
        return json.dumps(item)
    async def send(self,value):
        if self.closed: raise ConnectionError()
        self.sent.append(value)
    async def close(self):
        self.closed=True
        self.queue.put_nowait(None)


class Wake:
    def __init__(self): self.hit=False;self.feeds=0
    def reset(self): pass
    def feed(self,audio):
        self.feeds+=1
        result='Vera' if self.hit else None
        self.hit=False
        return result


class HybridTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.sockets=[];self.headers=[];self.frames=[];self.proposals=[]
        self.attention=VoiceAttention({'idleSeconds':120,'wakePhrases':['Vera'],'contextSeconds':60})
        self.health=SpeechHealth();self.health.attention=self.attention
        self.gate=PlaybackGate();self.wake=Wake()
        async def connect(url,**kwargs):
            self.headers.append(kwargs['additional_headers']);socket=Socket();self.sockets.append(socket);return socket
        self.stt=SonioxWakeSTTService({'language':'en-tr'},api_key='fixture-private-key-123',attention=self.attention,
            health=self.health,playback_gate=self.gate,connector=connect,wake=self.wake,endpoint_settle_seconds=.01)
        async def push(frame,*args): self.frames.append(frame)
        async def broadcast(frame,*args): self.proposals.append(frame)
        self.stt.push_frame=push;self.stt.broadcast_frame=broadcast
        self.audio=b'\x01\x00'*1600
    async def asyncTearDown(self): await self.stt._close()
    async def feed(self,audio=None):
        async for _ in self.stt.run_stt(self.audio if audio is None else audio): pass
    async def settle(self):
        for _ in range(6): await asyncio.sleep(0)
    def finals(self):
        return [f for f in self.frames if isinstance(f,TranscriptionFrame) and not isinstance(f,InterimTranscriptionFrame)]
    async def emit(self,tokens, *, wait_endpoint=True):
        await self.sockets[-1].queue.put({'tokens':tokens});await self.settle()
        if wait_endpoint and self.stt.endpoint_task and not self.stt.vad_speaking:
            await asyncio.wait_for(asyncio.shield(self.stt.endpoint_task),1)

    async def test_background_does_not_open_or_keep_a_paid_stream(self):
        await self.stt.set_attention('background')
        for _ in range(50): await self.feed()
        self.assertEqual(self.sockets,[])
        self.assertEqual(self.wake.feeds,50)
        self.assertLessEqual(len(self.stt.preroll),96000)
        self.assertEqual(self.attention.ring.__len__(),0)
        self.assertEqual(self.frames,[])

    async def test_manual_background_closes_before_return_and_stale_results_cannot_act(self):
        await self.feed();old=self.sockets[0]
        self.assertEqual(json.loads(old.sent[0])['language_hints'],['en','tr'])
        await self.stt.set_attention('background')
        self.assertTrue(old.closed)
        seconds=self.health.cloud_recognition['seconds']
        old.queue.put_nowait({'tokens':[{'text':'stale command','is_final':True},{'text':'<end>','is_final':True}]})
        for _ in range(3): await self.feed()
        self.assertEqual(len(self.sockets),1)
        self.assertEqual(self.finals(),[])
        self.assertFalse(self.health.cloud_recognition['connected'])
        self.assertEqual(self.health.cloud_recognition['seconds'],seconds)
        await self.stt.set_attention('active');await self.feed()
        self.assertEqual(len(self.sockets),2)
        self.assertEqual(self.sockets[1].sent[1],self.audio)

    async def test_wake_sends_only_the_waking_utterance_not_nearby_talk(self):
        await self.stt.set_attention('background')
        for _ in range(5): await self.feed(b'\x07\x00'*1600)   # someone else talking
        self.wake.take_utterance=lambda: b'\x09\x00'*800       # the detector's own wake utterance
        self.wake.hit=True;await self.feed()
        self.assertEqual(self.sockets[0].sent[1],b'\x09\x00'*800)
        self.assertNotIn(b'\x07\x00'*1600,self.sockets[0].sent)
        self.assertEqual(self.stt.preroll,bytearray())

    def told(self,socket=0):
        return [m for m in (json.loads(v) for v in self.sockets[socket].sent if isinstance(v,str)) if m.get('type')=='agent_text']

    async def test_only_words_about_to_be_heard_are_told_and_the_end_is_marked(self):
        await self.feed();self.assertEqual(self.told(),[])
        self.assertTrue(json.loads(self.sockets[0].sent[0])['enable_agent_text_input'])
        self.gate.barge_in=True;self.gate.begin_spoken();self.gate.begin_reply(1);self.gate.speaking=True
        self.gate.note_segment('A plaid jacket,',2.);self.gate.note_segment('or a coat?',1.)
        await self.feed();await self.feed()
        self.assertEqual([m['text'] for m in self.told()],['A plaid jacket, '])
        self.gate.played_seconds=1.5;await self.feed()
        self.assertEqual([m['text'] for m in self.told()][1:],['or a coat? '])
        self.gate.speaking=False;self.gate.pending_replies.clear();await self.feed();await self.feed()
        self.assertEqual([m.get('end_of_segment') for m in self.told()],[None,None,True])

    async def test_words_cut_off_by_the_caller_are_never_told(self):
        await self.feed();self.gate.barge_in=True;self.gate.begin_spoken();self.gate.begin_reply(1);self.gate.speaking=True
        self.gate.note_segment('First part.',3.);self.gate.note_segment('A private second part.',3.)
        await self.feed();self.gate.interrupt_reply();self.gate.played_seconds=9;await self.feed()
        self.assertNotIn('private',json.dumps(self.told()));self.assertTrue(self.told()[-1]['end_of_segment'])

    async def test_a_long_reply_is_told_to_its_end(self):
        await self.feed();self.gate.barge_in=True;self.gate.begin_spoken();self.gate.begin_reply(1);self.gate.speaking=True
        for n in range(450):
            self.gate.note_segment(f'Part {n}.',1.);self.gate.played_seconds+=1;await self.feed()
        self.assertEqual(self.told()[-1]['text'],'Part 449. ')

    async def test_nothing_is_told_while_only_the_wake_word_listens(self):
        await self.feed();await self.stt.set_attention('background')
        self.gate.note_segment('Private words.',2.);await self.feed()
        self.assertEqual(len(self.sockets),1);self.assertEqual(self.told(),[])

    async def test_a_refusal_of_spoken_words_keeps_the_call_listening(self):
        await self.feed();self.sockets[0].queue.put_nowait({'error_code':400,'error_message':'not supported'})
        await self.settle();self.stt.retry_at=0;await self.feed()
        self.assertEqual(self.attention.mode,'active');self.assertEqual(len(self.sockets),2)
        self.assertNotIn('enable_agent_text_input',json.loads(self.sockets[1].sent[0]))
        self.gate.note_segment('Hello.',1.);await self.feed();self.assertEqual(self.told(1),[])

    async def test_thats_all_returns_to_wake_listening_without_a_model_turn(self):
        await self.feed()
        await self.emit([{'text':"Okay, that's all",'is_final':True,'language':'en'},{'text':'<end>','is_final':True}])
        self.assertEqual(self.finals(),[])
        self.assertEqual(self.attention.mode,'background')
        spoken=[f.text for f in self.frames if isinstance(f,TTSSpeakFrame)]
        self.assertEqual(spoken,['Okay. Say Vera when you need me.'])

    async def test_keyword_retains_same_breath_audio_once_and_only_final_endpoint_admits(self):
        await self.stt.set_attention('background')
        await self.feed();self.wake.hit=True;await self.feed()
        self.assertEqual(self.attention.mode,'active');self.assertEqual(self.attention.wakes,1)
        self.assertEqual(self.sockets[0].sent[1],self.audio*2)
        await self.emit([{'text':'Vera please','is_final':False}])
        self.assertEqual(self.finals(),[])
        await self.emit([{'text':'Vera please search','is_final':True,'language':'en'},{'text':'<end>','is_final':True}])
        self.assertEqual([f.text for f in self.finals()],['Vera please search'])
        self.assertTrue(self.finals()[0].finalized)
        self.assertEqual(len(self.proposals),2)

    async def test_wake_only_acknowledges_without_an_llm_turn(self):
        await self.stt.set_attention('background');self.wake.hit=True;await self.feed()
        await self.emit([{'text':'Vera','is_final':True,'language':'tr'},{'text':'<end>','is_final':True}])
        self.assertEqual(self.finals(),[])
        self.assertEqual([f.text for f in self.frames if isinstance(f,TTSSpeakFrame)],['Dinliyorum.'])

    async def test_idle_transition_closes_stream_without_waiting_for_more_audio(self):
        await self.feed()
        self.attention.last_interaction-=121
        await self.stt._sync_mode()
        self.assertEqual(self.attention.mode,'background');self.assertTrue(self.sockets[0].closed)

    async def test_quota_error_closes_and_does_not_reconnect_on_every_audio_frame(self):
        await self.feed()
        self.sockets[-1].queue.put_nowait({'error_code':402,'error_type':'organization_balance_exhausted','error_message':'private provider details'})
        await self.settle()
        self.assertEqual(self.attention.mode,'background');self.assertTrue(self.sockets[0].closed)
        for _ in range(5): await self.feed()
        self.assertEqual(len(self.sockets),1)
        self.assertTrue(any(isinstance(f,ErrorFrame) for f in self.frames))
        self.assertNotIn('private provider details',str(self.frames))

    async def test_a_network_dip_keeps_listening_and_loses_no_sound(self):
        await self.feed()
        self.sockets[0].queue.put_nowait(None);await self.settle()   # the stream drops
        self.assertEqual(self.attention.mode,'active')
        before=b'\x05\x00'*1600
        await self.feed(before)                                       # said during the gap
        self.assertEqual(len(self.sockets),1)
        self.stt.retry_at=0;await self.feed()
        self.assertEqual(len(self.sockets),2)
        self.assertEqual(self.sockets[1].sent[1],before+self.audio)
        await self.emit([{'text':'Still here','is_final':True,'language':'en'},{'text':'<end>','is_final':True}])
        self.assertEqual([f.text for f in self.finals()],['Still here'])
        self.assertFalse(any(isinstance(f,ErrorFrame) for f in self.frames))

    async def test_listening_gives_up_after_repeated_failures_and_says_so(self):
        async def down(url,**kwargs): raise OSError('no network')
        self.stt.connector=down
        for _ in range(self.stt.max_dips+1):
            self.stt.retry_at=0;await self.feed()
        self.assertEqual(self.attention.mode,'background')
        self.assertEqual(sum(isinstance(f,ErrorFrame) for f in self.frames),1)

    async def test_echo_cannot_trigger_keyword_or_cloud_transcript(self):
        await self.stt.set_attention('background');self.gate.speaking=True;self.wake.hit=True
        await self.feed();self.assertEqual(self.wake.feeds,0);self.assertEqual(self.sockets,[])
        self.gate.speaking=False;self.wake.hit=False;await self.stt.set_attention('active');await self.feed()
        self.gate.speaking=True
        await self.emit([{'text':'echo thank you','is_final':True},{'text':'<end>','is_final':True}])
        self.assertEqual(self.finals(),[])

    async def test_mute_closes_and_hangup_clears_credentials(self):
        await self.feed()
        await self.stt.process_frame(STTMuteFrame(mute=True),FrameDirection.DOWNSTREAM)
        self.assertTrue(self.sockets[0].closed)
        await self.feed();self.assertEqual(len(self.sockets),1)
        await self.stt._close();self.assertEqual(self.stt._api_key,'');self.assertFalse(self.stt.preroll)

    async def test_mixed_language_uses_dominant_utterance_language(self):
        await self.feed()
        await self.emit([{'text':'Please check the current price of ','is_final':True,'language':'en'},
            {'text':'İstanbul','is_final':True,'language':'tr'},{'text':'<end>','is_final':True}])
        self.assertEqual(self.health.recognition_language,'en')

    async def test_foreground_barge_in_admits_natural_new_speech_but_not_the_spoken_reply(self):
        self.gate.barge_in=True
        self.gate.foreground=lambda:self.attention.mode=='active'
        self.gate.remember_spoken('The price is changing. Thank you for waiting.')
        self.gate.speaking=True
        await self.feed()
        self.assertEqual(self.sockets[0].sent[-1],self.audio,'AEC microphone audio must keep flowing during playback')
        await self.emit([{'text':'Thank you for waiting.','is_final':True},{'text':'<end>','is_final':True}])
        self.assertEqual(self.finals(),[])
        self.assertEqual(self.proposals,[],'Echo cannot broadcast an interruption proposal')
        await self.emit([{'text':'Aslında başka bir şey soracağım','is_final':False}])
        self.assertTrue(self.stt.turn_open,'Natural Turkish speech needs no wake phrase in foreground')
        await self.emit([{'text':'Aslında başka bir şey soracağım, can we change the topic?','is_final':True,'language':'tr'}, {'text':'<end>','is_final':True}])
        self.assertEqual([f.text for f in self.finals()],['Aslında başka bir şey soracağım, can we change the topic?'])
        await self.stt.set_attention('background')
        self.assertTrue(self.sockets[0].closed)
        before=self.wake.feeds;await self.feed();self.assertEqual(self.wake.feeds,before,'Playback still cannot wake the assistant in Background')

    async def interrupted_reply(self):
        self.gate.barge_in=True;self.stt.false_alarm_seconds=.05
        self.gate.remember_spoken('First point is ready. Second point is longer. Third point ends it.')
        for text in ('First point is ready.','Second point is longer.'):self.gate.note_segment(text,2.0)
        self.gate.speaking=True;self.gate.played_seconds=2.6
        self.gate.unspoken=self.gate.remaining_text()   # what SpokenReplyProbe keeps on an interruption
        await self.feed()

    async def test_a_false_alarm_continues_the_reply_from_the_clause_it_cut(self):
        await self.interrupted_reply()
        await self.emit([{'text':'uh hum','is_final':False}])
        self.assertTrue(self.stt.turn_open)
        await self.emit([])                              # the recogniser takes its guess back
        await asyncio.sleep(.06);await self.stt._check_false_alarm()
        self.assertFalse(self.stt.turn_open);self.assertEqual(self.finals(),[])
        self.assertEqual([f.text for f in self.frames if isinstance(f,TTSSpeakFrame)],
                         ['Second point is longer.','Third point ends it.'])
        await self.stt._check_false_alarm()
        self.assertEqual(self.health.resumed_replies,1)

    async def test_a_real_interruption_is_never_talked_over_by_the_old_reply(self):
        await self.interrupted_reply()
        await self.emit([{'text':'wait, something else','is_final':True,'language':'en'},{'text':'<end>','is_final':True}])
        self.assertEqual([f.text for f in self.finals()],['wait, something else'])
        await asyncio.sleep(.06);await self.stt._check_false_alarm()
        self.assertFalse([f for f in self.frames if isinstance(f,TTSSpeakFrame)])

    async def test_final_suffix_survives_multiple_batches_and_playback_generation_change(self):
        self.gate.barge_in=True
        await self.feed()
        await self.emit([{'text':'Please find the ','is_final':True,'language':'en'},{'text':'late','is_final':False}])
        self.gate.generation+=1
        await self.feed()
        await self.emit([{'text':'latest report, ','is_final':True,'language':'en'},{'text':'son iki sayfası da dahil.','is_final':False}])
        self.assertEqual(self.finals(),[])
        await self.emit([{'text':'son iki sayfası da dahil.','is_final':True,'language':'tr'},{'text':'<end>','is_final':True}])
        self.assertEqual([f.text for f in self.finals()],['Please find the latest report, son iki sayfası da dahil.'])
        self.assertEqual(soniox_config('en-tr')['model'],'stt-rt-v6')
        self.assertEqual(soniox_config('en-tr',['Nova'])['context']['terms'],['Nova'])
        self.assertNotIn('terms',soniox_config('en-tr')['context'])
        self.assertEqual(soniox_config('en-tr')['endpoint_latency_adjustment_level'],0)
        self.assertEqual(soniox_config('en-tr')['endpoint_sensitivity'],-.3)
        self.assertEqual(soniox_config('en-tr')['max_endpoint_delay_ms'],2000)

    async def test_early_provider_endpoint_cannot_submit_while_caller_is_still_speaking(self):
        await self.feed()
        await self.stt.process_frame(VADUserStartedSpeakingFrame(),FrameDirection.UPSTREAM)
        await self.emit([{'text':'No, I said','is_final':True,'language':'en'},
                         {'text':'<end>','is_final':True}])
        self.assertEqual(self.finals(),[], 'A provider endpoint must not submit a prefix while local VAD still hears the caller')
        await self.emit([{'text':'tell me a long story.','is_final':True,'language':'en'},
                         {'text':'<end>','is_final':True}])
        self.assertEqual(self.finals(),[])
        await self.stt.process_frame(VADUserStoppedSpeakingFrame(),FrameDirection.UPSTREAM)
        await asyncio.wait_for(asyncio.shield(self.stt.endpoint_task),1)
        self.assertEqual([f.text for f in self.finals()],['No, I said tell me a long story.'])
        self.assertEqual(self.health.endpoint_vad_deferrals,2)
        self.assertEqual(self.health.endpoint_continuations,1)

    async def test_last_word_draft_after_endpoint_cancels_submission_until_it_is_final(self):
        self.stt.endpoint_settle_seconds=self.stt.unfinished_settle_seconds=.08
        await self.feed()
        await self.emit([{'text':'Son kelimeyi de','is_final':True,'language':'tr'},
                         {'text':'<end>','is_final':True}],wait_endpoint=False)
        await self.emit([{'text':'yakala','is_final':False}],wait_endpoint=False)
        await asyncio.sleep(.12)
        self.assertEqual(self.finals(),[], 'An unconfirmed last word must hold the confirmed prefix, not become a command')
        await self.emit([{'text':' yakala.','is_final':True,'language':'tr'},
                         {'text':'<end>','is_final':True}])
        self.assertEqual([f.text for f in self.finals()],['Son kelimeyi de yakala.'])
        self.assertEqual(self.finals()[0].language.value,'tr')
        self.assertFalse(self.health.endpoint_pending)

    async def test_hub_hears_the_likely_last_words_before_it_is_sure(self):
        told=[];self.stt.on_almost_done=told.append
        self.stt.endpoint_settle_seconds=self.stt.unfinished_settle_seconds=.3
        self.attention.set_mode('active');await self.feed()
        await self.emit([{'text':'When is ','is_final':True},{'text':'my flight?','is_final':True},{'text':'<end>','is_final':True}],wait_endpoint=False)
        self.assertEqual(told,['When is my flight?'])
        self.assertEqual(self.finals(),[])  # still waiting to be sure

    async def test_a_pause_inside_a_sentence_waits_longer_than_a_finished_one(self):
        for text, finished in (('Remind me to call', False), ('Remind me to call Deniz.', True)):
            self.frames.clear()
            self.stt.endpoint_settle_seconds=.1;self.stt.unfinished_settle_seconds=.6
            await self.feed()
            await self.emit([{'text':text,'is_final':True,'language':'en'},{'text':'<end>','is_final':True}],wait_endpoint=False)
            await asyncio.sleep(.35)
            self.assertEqual([f.text for f in self.finals()],[text] if finished else [])
            if not finished:
                # The speaker goes on after the pause: one message, no lost words.
                await self.emit([{'text':' Deniz tomorrow.','is_final':True,'language':'en'},{'text':'<end>','is_final':True}])
                self.assertEqual([f.text for f in self.finals()],['Remind me to call Deniz tomorrow.'])

    async def test_background_mute_or_close_cancels_pending_tail_without_a_late_command(self):
        self.stt.endpoint_settle_seconds=self.stt.unfinished_settle_seconds=.08
        for action in ('background','mute','close'):
            await self.feed()
            await self.emit([{'text':'Do not send this abandoned prefix','is_final':True},
                             {'text':'<end>','is_final':True}],wait_endpoint=False)
            if action=='background': await self.stt.set_attention('background')
            elif action=='mute': await self.stt.process_frame(STTMuteFrame(mute=True),FrameDirection.DOWNSTREAM)
            else: await self.stt._close()
            await asyncio.sleep(.1)
            self.assertEqual(self.finals(),[])
            self.assertIsNone(self.stt.endpoint_task)
            self.assertFalse(self.health.endpoint_pending)
            self.assertFalse(self.stt.tokens)
            if action=='background': await self.stt.set_attention('active')
            elif action=='mute': await self.stt.process_frame(STTMuteFrame(mute=False),FrameDirection.DOWNSTREAM)

    async def test_connection_loss_after_partial_closes_the_proposed_turn(self):
        await self.feed();await self.emit([{'text':'unfinished','is_final':False}])
        self.assertTrue(self.stt.turn_open)
        self.sockets[-1].queue.put_nowait(None);await self.settle()
        self.assertFalse(self.stt.turn_open)
        self.assertEqual(len(self.proposals),2)
        self.assertEqual(self.finals(),[])

    async def test_long_foreground_stream_rolls_between_turns_without_replaying_audio(self):
        await self.feed();old=self.sockets[0]
        self.stt.cloud_started-=17401
        await self.feed()
        self.assertTrue(old.closed);self.assertEqual(len(self.sockets),2)
        self.assertEqual(self.sockets[1].sent[1:],[self.audio])
        self.assertEqual(self.attention.mode,'active');self.assertEqual(self.finals(),[])


class PipelineTests(unittest.IsolatedAsyncioTestCase):
    async def test_real_vad_feedback_holds_a_provider_split_and_delivers_the_last_word_once(self):
        from pipecat.tests.utils import run_test, SleepFrame
        from pipecat.pipeline.pipeline import Pipeline
        from pipecat.audio.vad.vad_analyzer import VADState
        from pipecat.processors.aggregators.llm_context import LLMContext
        from pipecat.processors.aggregators.llm_response_universal import LLMContextAggregatorPair
        from voice_pipeline import voice_user_turn_params
        from voice_attention import AttentionInputGate
        from playback_guard import PlaybackInputGuard
        state=VoiceAttention();health=SpeechHealth();health.attention=state
        gate=PlaybackGate(barge_in=True);health.playback_gate=gate
        context=LLMContext();observed=[]
        class ReplySocket(Socket):
            count=0
            async def send(self,value):
                await super().send(value)
                if not isinstance(value,bytes): return
                self.count+=1
                if self.count==1:
                    self.queue.put_nowait({'tokens':[{'text':'Tell me a long','is_final':True,'language':'en'},
                                                    {'text':'<end>','is_final':True}]})
                elif self.count==2:
                    observed.append((context.get_messages().copy(),stt.vad_speaking))
                    self.queue.put_nowait({'tokens':[{'text':'story.','is_final':True,'language':'en'},
                                                    {'text':'<end>','is_final':True}]})
        async def connect(*args,**kwargs): return ReplySocket()
        stt=SonioxWakeSTTService({'language':'en-tr'},api_key='fixture-private-key-123',attention=state,
            health=health,playback_gate=gate,connector=connect,wake=Wake())
        params=voice_user_turn_params(True)
        # Deterministic acoustic fixture, not a real microphone or ASR score.
        # Keep the real Pipecat VAD controller, upstream feedback and aggregator.
        async def simulated_activity(audio): return VADState.SPEAKING if any(audio) else VADState.QUIET
        params.vad_analyzer.analyze_audio=simulated_activity
        user,assistant=LLMContextAggregatorPair(context,user_params=params)
        audio=InputAudioRawFrame(b'\x01\x00'*1600,16000,1)
        down,_=await asyncio.wait_for(run_test(Pipeline([stt,PlaybackInputGuard(gate,mask_audio=False),
            AttentionInputGate(state,health),user]),frames_to_send=[audio,SleepFrame(.45),
            InputAudioRawFrame(audio.audio,16000,1),SleepFrame(.1),
            InputAudioRawFrame(bytes(3200),16000,1),SleepFrame(.65)],start_timeout=10),15)
        self.assertEqual(observed,[([],True)],'No LLM context may precede the caller’s last word')
        self.assertEqual(context.get_messages(),[{'role':'user','content':'Tell me a long story.'}])
        self.assertEqual(len([f for f in down if isinstance(f,LLMContextFrame)]),1)
        self.assertGreaterEqual(health.endpoint_vad_deferrals,1)
        self.assertFalse(health.endpoint_pending)
        self.assertIsNone(stt.endpoint_task)

    async def test_real_pipecat_aggregator_admits_one_complete_semantic_turn(self):
        from pipecat.tests.utils import run_test, SleepFrame
        from pipecat.pipeline.pipeline import Pipeline
        from pipecat.processors.aggregators.llm_context import LLMContext
        from pipecat.processors.aggregators.llm_response_universal import LLMContextAggregatorPair
        from voice_pipeline import voice_user_turn_params
        from voice_attention import AttentionInputGate
        state=VoiceAttention();health=SpeechHealth();health.attention=state;gate=PlaybackGate();health.playback_gate=gate
        class ReplySocket(Socket):
            async def send(self,value):
                await super().send(value)
                if isinstance(value,bytes):
                    self.queue.put_nowait({'tokens':[{'text':'Can you hear','is_final':False}]})
                    self.queue.put_nowait({'tokens':[{'text':'Can you hear me?','is_final':True,'language':'en'},{'text':'<end>','is_final':True}]})
        async def connect(*args,**kwargs):return ReplySocket()
        stt=SonioxWakeSTTService({'language':'en-tr'},api_key='fixture-private-key-123',attention=state,
            health=health,playback_gate=gate,connector=connect,wake=Wake())
        context=LLMContext();user,assistant=LLMContextAggregatorPair(context,user_params=voice_user_turn_params(True))
        down,_=await asyncio.wait_for(run_test(Pipeline([stt,AttentionInputGate(state,health),user]),
            frames_to_send=[InputAudioRawFrame(b'\x01\x00'*1600,16000,1),SleepFrame(sleep=.6)],start_timeout=10),15)
        contexts=[f for f in down if isinstance(f,LLMContextFrame)]
        self.assertEqual(len(contexts),1)
        self.assertEqual(context.get_messages(),[{'role':'user','content':'Can you hear me?'}])
        self.assertTrue(stt.closed);self.assertIsNone(stt.socket);self.assertEqual(stt._api_key,'')


if __name__=='__main__': unittest.main()

