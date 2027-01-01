"""Local decoder integration, synthetic frames/audio, no network or model API."""
import importlib.util
import io
from pathlib import Path
import tempfile
import unittest
import wave

ROOT=Path(__file__).resolve().parents[1]
spec=importlib.util.spec_from_file_location('hub_media',ROOT/'packages/harness-overlay/voice/media_inspect.py')
media=importlib.util.module_from_spec(spec)
spec.loader.exec_module(media)


class MediaTest(unittest.TestCase):
    def test_urls(self):
        self.assertEqual(media.canonical_url('https://www.instagram.com/reel/abc/?tracking=yes'),'https://www.instagram.com/reel/abc/')
        for value in ['https://localhost/file','file:///private','https://user:pass@instagram.com/reel/a/']:
            with self.assertRaises(ValueError):media.canonical_url(value)

    def test_real_local_frames_and_partial_coverage(self):
        import av
        import numpy as np
        with tempfile.TemporaryDirectory(prefix='hub-media-local-') as folder:
            root=Path(folder)
            path=root/'synthetic.mp4'
            with av.open(str(path),'w') as out:
                stream=out.add_stream('mpeg4',rate=8)
                stream.width=160;stream.height=96;stream.pix_fmt='yuv420p'
                for i in range(48):
                    pixels=np.zeros((96,160,3),dtype=np.uint8)
                    pixels[:,:,0 if i<24 else 2]=220
                    for packet in stream.encode(av.VideoFrame.from_ndarray(pixels,format='rgb24')):out.mux(packet)
                for packet in stream.encode():out.mux(packet)
            report=media.inspect(dict(inputPath=str(path),outDir=str(root/'frames'),startSeconds=3,durationSeconds=2,transcribe=False))
            self.assertEqual(len(report['frames']),6)
            self.assertTrue(all(3<=f['seconds']<=5 for f in report['frames']))
            self.assertIn('sampled',report['coverage'])
            self.assertEqual(report['audioCoverage'],'no audio stream')
            from PIL import Image
            blue=np.asarray(Image.open(root/'frames'/report['frames'][0]['file'])).mean(axis=(0,1))
            self.assertGreater(blue[2],blue[0]+100)

    def test_silence_never_becomes_invented_transcript(self):
        with tempfile.TemporaryDirectory(prefix='hub-media-silence-') as folder:
            root=Path(folder);path=root/'silence.wav'
            with wave.open(str(path),'wb') as audio:
                audio.setnchannels(1);audio.setsampwidth(2);audio.setframerate(16000);audio.writeframes(b'\0\0'*32000)
            report=media.inspect(dict(inputPath=str(path),outDir=str(root/'out'),transcribe=True))
            self.assertEqual(report['transcript'],[])
            self.assertIn('silence',report['audioCoverage'])

    def source(self,folder,outcomes,**info):
        """A public video without the network: every download takes the next outcome."""
        asked=[]
        class Fake:
            def __init__(self,options):self.options=options
            def __enter__(self):return self
            def __exit__(self,*_):return False
            def extract_info(self,url,download):asked.append(url);return dict(title='Trip',duration=100,**info)
            def sanitize_info(self,value,_clean):return value
            def prepare_filename(self,_):return str(Path(folder)/'source-video.mp4')
            def process_ie_result(self,value,download):
                result=outcomes.pop(0) if outcomes else None
                if isinstance(result,Exception):raise result
                if result:(Path(folder)/result).write_text('WEBVTT\n\n00:00:01.000 --> 00:00:03.000\nWe reached the lake.\n')
                return value
        real=media._downloader;media._downloader=lambda *_,**options:Fake(options);self.addCleanup(setattr,media,'_downloader',real)
        pause=media.time.sleep;media.time.sleep=lambda _:None;self.addCleanup(setattr,media.time,'sleep',pause)
        return asked

    def test_a_refused_download_is_asked_for_again(self):
        with tempfile.TemporaryDirectory(prefix='hub-media-again-') as folder:
            asked=self.source(folder,[RuntimeError('HTTP Error 403: Forbidden'),'source-video.mp4'])
            source=media._Source('https://youtu.be/abcdefghijk',Path(folder))
            self.assertEqual(source.fetch('bv','source-video').name,'source-video.mp4')
            self.assertEqual(len(asked),2,'The second try has a new address')

    def test_words_are_kept_when_the_pictures_are_refused(self):
        with tempfile.TemporaryDirectory(prefix='hub-media-words-') as folder:
            self.source(folder,['captions.en.vtt']+[RuntimeError('HTTP Error 403: Forbidden')]*9,language='en',subtitles={'en':[{}]})
            report=media.overview(dict(url='https://youtu.be/abcdefghijk',outDir=folder))
            self.assertIn('We reached the lake',report['transcript'])
            self.assertEqual(report['sheets'],[])
            self.assertIn('NOT seen',report['warnings'][0])

    def test_preview_pictures_stand_for_their_moments(self):
        from PIL import Image
        with tempfile.TemporaryDirectory(prefix='hub-media-preview-') as folder:
            board=dict(format_note='storyboard',width=320,height=180,rows=1,columns=2,fps=.02,fragments=[{'url':'https://i.ytimg.com/a.jpg'}])
            self.source(folder,[],formats=[board])
            sheet=Image.new('RGB',(640,180),(255,0,0));sheet.paste((0,0,255),(320,0,640,180));data=io.BytesIO();sheet.save(data,'JPEG')
            source=media._Source('https://youtu.be/abcdefghijk',Path(folder))
            fake=media._downloader;media._downloader=lambda *a,**k:type('Net',(),dict(__enter__=lambda s:s,__exit__=lambda *_:False,urlopen=lambda s,_:io.BytesIO(data.getvalue())))()
            frames=source.previews(170);media._downloader=fake
            self.assertEqual([at for at,_ in frames],[25,75])
            self.assertGreater(frames[1][1].getpixel((9,9))[2],200,'The second moment is the blue one')
            board['fragments'][0]['url']='https://elsewhere.test/a.jpg'
            self.assertEqual(source.previews(170),[],'Only the platform itself is asked for pictures')


if __name__=='__main__':unittest.main()
