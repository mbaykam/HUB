"""Bounded local video/audio evidence. No browser cookies, login or cloud API."""
from concurrent.futures import ThreadPoolExecutor
import copy
import io
import json
import math
import os
from pathlib import Path
import sys
import time
from urllib.parse import urlparse

MAX_BYTES = 25_000_000
ATTACHED_BYTES = 200_000_000
MAX_SECONDS = 120
# Whole-video overview: a few moments where the picture changes, on one or
# two contact sheets, plus the words (captions first, local speech otherwise).
OVERVIEW_BYTES = 300_000_000
OVERVIEW_SECONDS = 3 * 3600
TRANSCRIBE_SECONDS = 4 * 3600
TRANSCRIPT_CHARS = 14_000


def canonical_url(value):
    url = urlparse(value)
    if url.scheme != 'https' or url.username or url.password or url.port not in (None, 443):
        raise ValueError('Use a public HTTPS reel or video link')
    host = (url.hostname or '').lower()
    import re
    if host in ('instagram.com', 'www.instagram.com'):
        match = re.fullmatch(r'/(reel|reels|p|tv)/([A-Za-z0-9_-]{1,100})/?', url.path)
        if match:
            return 'https://www.instagram.com/' + ('reel' if match[1] == 'reels' else match[1]) + '/' + match[2] + '/'
    if host in ('youtube.com', 'www.youtube.com', 'm.youtube.com', 'music.youtube.com', 'youtu.be'):
        from urllib.parse import parse_qs
        if host == 'youtu.be':
            key = url.path[1:]
        else:
            match = re.fullmatch(r'/(?:shorts|live|embed)/([A-Za-z0-9_-]{11})/?', url.path)
            key = match[1] if match else parse_qs(url.query).get('v', [''])[0]
        if re.fullmatch(r'[A-Za-z0-9_-]{11}', key):
            return 'https://www.youtube.com/watch?v=' + key
    if host in ('tiktok.com', 'www.tiktok.com', 'm.tiktok.com'):
        match = re.fullmatch(r'/@([A-Za-z0-9_.]{1,60})/video/(\d{5,30})/?', url.path)
        if match:
            return 'https://www.tiktok.com/@' + match[1] + '/video/' + match[2]
    if host in ('vm.tiktok.com', 'vt.tiktok.com'):
        match = re.fullmatch(r'/([A-Za-z0-9]{5,20})/?', url.path)
        if match:
            return 'https://' + host + '/' + match[1] + '/'
    if host in ('x.com', 'www.x.com', 'twitter.com', 'www.twitter.com', 'mobile.twitter.com'):
        match = re.fullmatch(r'/([A-Za-z0-9_]{1,30})/status/(\d{5,30})(?:/video/\d)?/?', url.path)
        if match:
            return 'https://x.com/' + match[1] + '/status/' + match[2]
    if host in ('vimeo.com', 'www.vimeo.com'):
        match = re.fullmatch(r'/(\d{4,15})/?', url.path)
        if match:
            return 'https://vimeo.com/' + match[1]
    raise ValueError('Supported links: public YouTube, Instagram, TikTok, X and Vimeo videos. Attach other videos in HUB.')


def inspect(job):
    import av
    import numpy as np
    output = Path(job['outDir']).resolve()
    output.mkdir(parents=True, exist_ok=True)
    start, seconds = float(job.get('startSeconds', 0)), float(job.get('durationSeconds', 60))
    if not math.isfinite(start) or not math.isfinite(seconds) or not 0 <= start <= 4*3600 or not 1 <= seconds <= MAX_SECONDS:
        raise ValueError('Choose a start time and a clip of 1–120 seconds')
    path, sound, title = (acquire(job['url'], output) if job.get('url') else (Path(job['inputPath']).resolve(), None, 'Attached media'))
    def load(item):
        if item.is_symlink() or not item.is_file() or not 0 < item.stat().st_size <= ATTACHED_BYTES:
            raise ValueError('Use a regular video/audio attachment under 200 MB')
        return item.read_bytes()
    # Decode bytes, with external protocols disabled. A media file cannot load
    # an HLS playlist, local companion file or remote URL through the decoder.
    data = load(path)
    sound_data = load(sound) if sound else data
    def container(source=None):
        media = av.open(io.BytesIO(source or data), mode='r', options={'protocol_whitelist': 'pipe', 'enable_drefs': '0', 'use_absolute_path': '0'})
        if not set(media.format.name.split(',')) & {'mov','mp4','m4a','3gp','3g2','mj2','matroska','webm','wav','mp3','ogg','flac','caf','aac','amr','aiff'}:
            media.close()
            raise ValueError('Unsupported media container; attach MP4, WebM, WAV or MP3')
        return media
    frames, warnings = [], []
    with container() as media:
        total = float(media.duration / av.time_base) if media.duration else None
        if total is not None and start >= total:
            raise ValueError('Start time is beyond the end of this media')
        end = min(start + seconds, total) if total else start + seconds
        if media.streams.video:
            video = media.streams.video[0]
            if video.codec_context.width * video.codec_context.height > 4096*4096:
                raise ValueError('Video resolution exceeds the local inspection limit')
            video.codec_context.thread_count = 2
            origin = float((video.start_time or 0) * video.time_base)
            for index in range(6):
                target = start + (end-start)*index/6
                media.seek(int((target+origin)/video.time_base), stream=video, backward=True)
                for count, frame in enumerate(media.decode(video)):
                    at = float(frame.time or 0) - origin
                    if at + .02 < target and count < 1200:
                        continue
                    if at > end or count >= 1200:
                        break
                    image = frame.to_image()
                    image.thumbnail((768,768))
                    name = f'frame-{index}.jpg'
                    image.convert('RGB').save(output/name, quality=80)
                    frames.append({'file':name,'seconds':round(at,3)})
                    break
    audio, audio_present = [], False
    with container(sound_data) as media:
        if media.streams.audio:
            audio_present = True
            stream = media.streams.audio[0]
            stream.codec_context.thread_count = 2
            origin = float((stream.start_time or 0) * stream.time_base)
            media.seek(int((start+origin)/stream.time_base), stream=stream, backward=True)
            resampler = av.AudioResampler(format='s16', layout='mono', rate=16000)
            collected = 0
            for frame in media.decode(stream):
                at = float(frame.time or 0) - origin
                if at > end:
                    break
                for item in resampler.resample(frame):
                    samples = item.to_ndarray().reshape(-1)
                    skip = max(0, round((start-at)*16000))
                    take = min(len(samples), round((end-at)*16000))
                    part = samples[skip:take]
                    audio.append(part)
                    collected += len(part)
                if collected >= MAX_SECONDS*16000:
                    break
    transcript = []
    audio_coverage = 'no audio stream' if not audio_present else 'not transcribed'
    if audio and job.get('transcribe', True):
        samples = np.concatenate(audio).astype(np.float32)/32768
        if np.max(np.abs(samples), initial=0) < .008:
            audio_coverage = 'audio present; silence or too quiet to transcribe'
        else:
            try:
                model, name = _model()
                for offset in range(0,len(samples),20*16000):
                    segments, info = model.transcribe(samples[offset:offset+20*16000],beam_size=1,language=None,vad_filter=True,condition_on_previous_text=False)
                    for segment in segments:
                        if segment.text.strip():
                            transcript.append({'start':round(start+offset/16000+segment.start,2),'end':round(start+offset/16000+segment.end,2),'language':info.language,'text':segment.text.strip()[:1500]})
                audio_coverage = f'local Whisper {name}, automatically detected language per 20-second section; recognition can be imperfect'
            except Exception:
                warnings.append('Local transcription unavailable. The frames do not establish spoken content; do not invent a transcript.')
    return dict(title=title,totalSeconds=total,clip={'start':start,'end':end},frames=frames,transcript=transcript[:200],audioCoverage=audio_coverage,warnings=warnings,coverage='Six sampled frames at most; motion between frames and any unsampled interval were not observed.')


def _downloader(directory, limit, **extra):
    sys.path.insert(0, str(Path.home()/'.dsh'/'hub-media'/'python'))
    from yt_dlp import YoutubeDL

    class Quiet:
        def debug(self, *_): pass
        def warning(self, *_): pass
        def error(self, *_): pass

    def too_long(info, *, incomplete=False):
        if (info.get('duration') or 0) > OVERVIEW_SECONDS:
            return 'Video is longer than three hours'
    return YoutubeDL(dict(quiet=True, logger=Quiet(), noplaylist=True, playlistend=1, plugin_dirs=[], cachedir=False,
                          socket_timeout=10, retries=2, extractor_retries=1, fragment_retries=2, max_filesize=limit,
                          restrictfilenames=True, match_filter=too_long, enable_file_urls=False,
                          external_downloader={}, postprocessors=[], **extra))


class _Source:
    """One public video: the platform is asked about it once, then the pieces
    that are needed are fetched, several at the same time."""
    def __init__(self, url, directory):
        self.url, self.directory = canonical_url(url), directory
        self.info = self.ask()
        self.title = str(self.info.get('title') or 'Public video')[:200]
        self.duration = self.info.get('duration')
        if self.duration and self.duration > OVERVIEW_SECONDS:
            raise ValueError('Video is longer than three hours')

    def ask(self):
        with _downloader(self.directory, OVERVIEW_BYTES) as probe:
            info = probe.extract_info(self.url, download=False)
            if not info or info.get('_type') in ('playlist', 'multi_video'):
                raise ValueError('Choose one video or attach its file')
            return probe.sanitize_info(info, True)

    def _pull(self, limit, **options):
        """Platforms refuse a single download now and then although the next
        one works, so a refused one is asked for again with a new address."""
        info = self.info
        for attempt in range(3):
            try:
                with _downloader(self.directory, limit, **options) as downloader:
                    got = downloader.process_ie_result(copy.deepcopy(info), download=True)
                    return Path(downloader.prepare_filename(got)).resolve()
            except Exception as error:
                if 'format is not available' in str(error):
                    return None
                if attempt == 2 or isinstance(error, ValueError):
                    raise
                time.sleep(.5 + attempt)
                info = self.ask()

    def fetch(self, fmt, name, limit=OVERVIEW_BYTES):
        path = self._pull(limit, format=fmt, outtmpl=str(self.directory/(name + '.%(ext)s')))
        if path and path.parent != self.directory.resolve():
            raise ValueError('The platform did not provide a downloadable video')
        # yt-dlp skips files over max_filesize without raising.
        return path if path and path.is_file() else None

    def captions(self):
        language, automatic = _pick_caption(self.info)
        if not language:
            return [], None
        try:
            self._pull(OVERVIEW_BYTES, skip_download=True, writesubtitles=not automatic, writeautomaticsub=automatic,
                       subtitleslangs=[language], subtitlesformat='vtt', outtmpl=str(self.directory/'captions.%(ext)s'))
            for file in self.directory.glob('captions*.vtt'):
                if file.is_file() and not file.is_symlink() and file.stat().st_size < 20_000_000:
                    return _parse_vtt(file.read_text('utf-8', errors='replace')), language
        except Exception:
            pass
        return [], None

    def previews(self, least):
        """Moments from the small pictures a platform shows above its time bar.
        They cover the whole video, so it need not be fetched for an overview."""
        from PIL import Image
        boards = [item for item in self.info.get('formats') or []
                  if item.get('format_note') == 'storyboard' and item.get('fragments') and item.get('fps') and item.get('rows') and item.get('columns')
                  and min(item.get('width') or 0, item.get('height') or 0) >= least]
        if not boards or not self.duration:
            return []
        board = max(boards, key=lambda item: item['width'])
        width, height, columns, each = int(board['width']), int(board['height']), int(board['columns']), int(board['rows'] * board['columns'])
        count = min(int(self.duration * board['fps']), len(board['fragments']) * each)
        wanted = min(48, count)
        places = sorted({int(count * (index + .5) / wanted) for index in range(wanted)}) if wanted else []
        sheets = {}

        def read(number):
            address = board['fragments'][number]['url']
            parts = urlparse(address)
            if parts.scheme != 'https' or not (parts.hostname or '').endswith('.ytimg.com'):
                raise ValueError('Unexpected address of a preview picture')
            for attempt in range(3):
                try:
                    with _downloader(self.directory, OVERVIEW_BYTES) as downloader:
                        data = downloader.urlopen(address).read(3_000_000)
                    sheets[number] = Image.open(io.BytesIO(data)).convert('RGB')
                    return
                except Exception:
                    if attempt == 2:
                        raise
                    time.sleep(.3 + attempt)
        with ThreadPoolExecutor(6) as pool:
            for task in [pool.submit(read, number) for number in sorted({place // each for place in places})]:
                try:
                    task.result()
                except Exception:
                    continue
        candidates = []
        for place in places:
            sheet, index = sheets.get(place // each), place % each
            x, y = index % columns * width, index // columns * height
            # The last sheet can end earlier.
            if sheet and x + width <= sheet.width and y + height <= sheet.height:
                candidates.append(_candidate((place + .5) / board['fps'], sheet.crop((x, y, x + width, y + height))))
        return _choose(candidates, 24 if self.duration > 600 else 12)


def acquire(url, directory):
    """The picture and the sound for a closer look at a part."""
    source = _Source(url, directory)
    length = source.duration or 0
    # One small file with picture and sound when the platform offers it.
    if length <= 180:
        path = source.fetch('best[height<=720][ext=mp4]/best[height<=720]', 'source', MAX_BYTES)
        if path:
            return path, None, source.title
    # Instagram often offers only full-size combined files (over the limit)
    # plus separate small picture and sound tracks: take those separately.
    height = 960 if length <= 180 else 720 if length <= 1200 else 360
    with ThreadPoolExecutor(2) as pool:
        video = pool.submit(source.fetch, f'bv[height<={height}][ext=mp4]/bv[height<={height}]/wv', 'source-video', ATTACHED_BYTES)
        audio = pool.submit(source.fetch, 'ba[ext=m4a]/ba', 'source-audio', ATTACHED_BYTES)
        if video.result():
            return video.result(), audio.result(), source.title
    path = source.fetch('worst[ext=mp4]/worst', 'source', ATTACHED_BYTES)
    if path:
        return path, None, source.title
    raise ValueError('The platform did not provide a video under 200 MB; attach a shorter clip')


def _pick_caption(info):
    """The original-language captions: written ones first, then automatic ones (never machine translations)."""
    spoken = (info.get('language') or '').split('-')[0]
    for key, automatic in (('subtitles', False), ('automatic_captions', True)):
        languages = [name for name in (info.get(key) or {}) if name != 'live_chat']
        if not languages:
            continue
        if automatic:
            original = [name for name in languages if name.endswith('-orig')]
            if original:
                return original[0], True
        for wanted in ([spoken] if spoken else []) + ['tr', 'en']:
            for name in languages:
                if name == wanted or (not automatic and name.startswith(wanted + '-')):
                    return name, automatic
        if not automatic:
            return languages[0], False
    return None, None


def _parse_vtt(text):
    import html
    import re
    stamp = re.compile(r'(?:(\d+):)?(\d{2}):(\d{2})[.,](\d{3})\s+-->')
    cues, last, at = [], '', None
    for line in text.splitlines():
        found = stamp.match(line.strip())
        if found:
            at = int(found[1] or 0)*3600 + int(found[2])*60 + int(found[3]) + int(found[4])/1000
            continue
        if at is None:
            continue
        clean = html.unescape(re.sub(r'<[^>]+>', '', line)).strip()
        # Automatic captions roll: each cue repeats the line before it.
        if not clean or clean == last:
            continue
        last = clean
        cues.append((at, clean))
    return cues


def _clock(seconds):
    seconds = int(seconds)
    return f'{seconds//3600}:{seconds//60%60:02d}:{seconds%60:02d}' if seconds >= 3600 else f'{seconds//60}:{seconds%60:02d}'


def _transcript_text(cues):
    """Paragraphs of about 30 seconds, each with its start time; long videos are shortened evenly, not cut off."""
    paragraphs, start, words = [], None, []
    for at, text in cues:
        if start is not None and at - start >= 30:
            paragraphs.append((start, ' '.join(words)))
            start, words = None, []
        if start is None:
            start = at
        words.append(text)
    if words:
        paragraphs.append((start, ' '.join(words)))
    total = sum(len(text) + 10 for _, text in paragraphs)
    shortened = total > TRANSCRIPT_CHARS
    ratio = TRANSCRIPT_CHARS / total if shortened else 1
    lines = []
    for at, text in paragraphs:
        keep = max(100, int(len(text) * ratio))
        lines.append(f'[{_clock(at)}] ' + (text if len(text) <= keep else text[:keep].rsplit(' ', 1)[0] + ' …'))
    return '\n'.join(lines), shortened


def _acquire_overview(url, directory):
    """Words, moments and, only where those are missing, the sound and a small copy of the picture."""
    source = _Source(url, directory)
    with ThreadPoolExecutor(3) as pool:
        words, previews = pool.submit(source.captions), pool.submit(source.previews, 170)
        cues, language = words.result()
        sound = None if cues else pool.submit(source.fetch, 'wa[ext=m4a]/wa/ba[ext=m4a]/ba', 'source-audio')
        frames, picture, problem = [], None, None
        try:
            frames = previews.result()
        except Exception:
            pass
        if not frames:
            try:
                if (source.duration or 0) <= 600:
                    picture = source.fetch('best[height<=480][ext=mp4]/best[height<=480]/worst[ext=mp4]/worst', 'source')
                if not picture:
                    picture = source.fetch('bv[height<=360][ext=mp4]/bv[height<=360]/wv', 'source-video')
            except Exception as error:
                problem = error
            if not picture:
                try:
                    frames = source.previews(60)
                except Exception:
                    pass
        try:
            sound = sound and sound.result()
        except Exception as error:
            sound, problem = None, problem or error
    if not picture and not sound and not frames and not cues:
        raise problem or ValueError('The platform did not provide this video')
    return dict(picture=picture, sound=sound, title=source.title, seconds=source.duration, cues=cues, language=language, frames=frames)


def _open(data):
    import av
    media = av.open(io.BytesIO(data), mode='r', options={'protocol_whitelist': 'pipe', 'enable_drefs': '0', 'use_absolute_path': '0'})
    if not set(media.format.name.split(',')) & {'mov','mp4','m4a','3gp','3g2','mj2','matroska','webm','wav','mp3','ogg','flac','caf','aac','amr','aiff'}:
        media.close()
        raise ValueError('Unsupported media container; attach MP4, MOV, WebM, WAV or MP3')
    return media


def _candidate(at, image):
    import numpy as np
    return max(0, at), image, np.asarray(image.convert('L').resize((32, 18)), dtype=np.float32)


def _choose(candidates, wanted):
    """The moments that differ most from each other, spread over the video."""
    import numpy as np
    chosen = [0] if candidates else []
    while len(chosen) < min(wanted, len(candidates)):
        best, score = None, -1.0
        for index in range(len(candidates)):
            if index in chosen:
                continue
            change = min(float(np.mean(np.abs(candidates[index][2] - candidates[other][2]))) for other in chosen)
            spread = min(abs(index - other) for other in chosen) / len(candidates)
            value = change * (.5 + spread)
            if value > score:
                best, score = index, value
        chosen.append(best)
    return [(candidates[i][0], candidates[i][1]) for i in sorted(chosen)]


def _keyframes(data):
    """Moments spread over the whole video, preferring the ones where the picture changes most:
    twelve for a short video, twenty-four for one over ten minutes."""
    with _open(data) as media:
        total = float(media.duration / 1_000_000) if media.duration else None
        if not media.streams.video:
            return [], total, False
        video = media.streams.video[0]
        width, height = video.codec_context.width, video.codec_context.height
        if width * height > 4096*4096:
            raise ValueError('Video resolution exceeds the local inspection limit')
        if not total and video.duration:
            total = float(video.duration * video.time_base)
        span = total or 60
        video.codec_context.thread_count = 2
        origin = float((video.start_time or 0) * video.time_base)
        count = 48 if span > 60 else 24
        wanted = 24 if span > 600 else 12
        candidates = []
        for index in range(count):
            target = span * (index + .5) / count
            media.seek(int((target+origin)/video.time_base), stream=video, backward=True)
            for step, frame in enumerate(media.decode(video)):
                at = float(frame.time or 0) - origin
                if at + .05 < target and step < 600:
                    continue
                image = frame.to_image()
                # Phones store portrait video sideways with a turn to apply (counter-clockwise degrees, as PIL takes them).
                turn = round(getattr(frame, 'rotation', 0) or 0) % 360
                if turn in (90, 180, 270):
                    image = image.rotate(turn, expand=True)
                image.thumbnail((480, 480))
                candidates.append(_candidate(at, image))
                break
    upright = bool(candidates) and candidates[0][1].height > candidates[0][1].width
    return _choose(candidates, wanted), total, upright


def _contact_sheets(frames, upright, output):
    from PIL import Image, ImageDraw
    tile_w, tile_h, columns = (180, 320, 6) if upright else (320, 180, 4)
    per_sheet = columns * (2 if upright else 3)
    sheets = []
    for number, first in enumerate(range(0, len(frames), per_sheet)):
        group = frames[first:first + per_sheet]
        rows = -(-len(group) // columns)
        sheet = Image.new('RGB', (columns*tile_w, rows*tile_h), (0, 0, 0))
        draw = ImageDraw.Draw(sheet)
        for index, (at, image) in enumerate(group):
            tile = image.convert('RGB')
            tile.thumbnail((tile_w, tile_h))
            x, y = index % columns * tile_w, index // columns * tile_h
            sheet.paste(tile, (x + (tile_w - tile.width)//2, y + (tile_h - tile.height)//2))
            label = _clock(at)
            draw.rectangle([x + 3, y + 3, x + 9 + 7*len(label), y + 18], fill=(0, 0, 0))
            draw.text((x + 6, y + 5), label, fill=(255, 230, 0))
        name = f'sheet-{number}.jpg'
        sheet.save(output/name, quality=78)
        sheets.append({'file': name, 'seconds': [round(at, 1) for at, _ in group]})
    return sheets


# Whisper small runs at roughly talking speed or better on this kind of PC. The
# base model is faster but gets one Turkish word in three wrong (measured on
# read speech: base 34% wrong, small 16%), so it is only used without small.
BLOCK_SECONDS = 300


def _model():
    from faster_whisper import WhisperModel
    from speech_settings import whisper_path
    try:
        name, path = 'small', whisper_path('small')
    except (FileNotFoundError, ValueError, RuntimeError):
        name, path = 'base', whisper_path('base')
    return WhisperModel(str(path), device='cpu', compute_type='int8', cpu_threads=4, local_files_only=True), name


def _sound(data, limit):
    """The sound in blocks of about five minutes, each cut in a quiet moment, so
    a recording of hours neither fills the memory nor waits for its own end."""
    import av
    import numpy as np
    with _open(data) as media:
        if not media.streams.audio:
            return
        stream = media.streams.audio[0]
        stream.codec_context.thread_count = 2
        resampler = av.AudioResampler(format='s16', layout='mono', rate=16000)
        waiting, size, start = [], 0, 0
        for frame in media.decode(stream):
            for item in resampler.resample(frame):
                part = item.to_ndarray().reshape(-1)
                waiting.append(part)
                size += len(part)
            if start + size >= limit*16000:
                break
            if size >= BLOCK_SECONDS*16000:
                samples = np.concatenate(waiting)
                tail = samples[-20*16000:]
                loud = np.abs(tail[:len(tail)//4800*4800].astype(np.float32)).reshape(-1, 4800).mean(axis=1)
                cut = len(samples) - len(tail) + int(np.argmin(loud))*4800 + 2400
                yield start/16000, samples[:cut].astype(np.float32)/32768
                waiting, size, start = [samples[cut:]], len(samples) - cut, start + cut
        if size:
            yield start/16000, np.concatenate(waiting)[:max(0, int(limit*16000) - start)].astype(np.float32)/32768


def _heard(data, limit, found):
    """What is said, piece by piece as it is recognized. `found` gets the model,
    the language and the length. The language is asked again for every block."""
    import numpy as np
    model = None
    for offset, samples in _sound(data, limit):
        found['seconds'] = offset + len(samples)/16000
        if np.max(np.abs(samples), initial=0) < .008:
            continue
        if model is None:
            model, found['model'] = _model()
        segments, info = model.transcribe(samples, beam_size=1, language=None, vad_filter=True, condition_on_previous_text=False)
        for segment in segments:
            if segment.text.strip():
                found.setdefault('language', info.language)
                yield offset + segment.start, segment.text.strip()


def _note(found, limit):
    if 'seconds' not in found:
        return 'no audio stream'
    if 'model' not in found:
        return 'audio present; silence or too quiet to transcribe'
    return f'local Whisper {found["model"]}; recognition can be imperfect' + (f'; only the first {_clock(limit)} was transcribed' if found['seconds'] >= limit - 1 else '')


def _speech(data, limit):
    found = {}
    cues = list(_heard(data, limit, found))
    return cues, _note(found, limit), found.get('language')


def transcribe_file(path):
    """Lines of a recording with their times, as soon as each is known."""
    found, first = {}, True
    for start, text in _heard(Path(path).read_bytes(), TRANSCRIBE_SECONDS, found):
        if first:
            yield f'[local Whisper {found["model"]}, language {found["language"]}; recognition can be imperfect]'
            first = False
        yield f'[{_clock(start)}] {text}'
    if found.get('seconds', 0) >= TRANSCRIBE_SECONDS - 1:
        yield f'[The recording goes on; only the first {_clock(TRANSCRIBE_SECONDS)} was turned into text.]'


def overview(job):
    output = Path(job['outDir']).resolve()
    output.mkdir(parents=True, exist_ok=True)
    warnings, frames, total = [], [], None
    if job.get('url'):
        got = _acquire_overview(job['url'], output)
        picture, sound, title, cues, language, frames, total = (got[key] for key in ('picture', 'sound', 'title', 'cues', 'language', 'frames', 'seconds'))
        source_kind = 'captions' if cues else None
    else:
        picture, sound, title, cues, language, source_kind = Path(job['inputPath']).resolve(), None, 'Attached video', [], None, None

    def load(item):
        if item.is_symlink() or not item.is_file() or not 0 < item.stat().st_size <= OVERVIEW_BYTES:
            raise ValueError('Use a regular video/audio file under 300 MB')
        return item.read_bytes()
    picture_data = load(picture) if picture else None
    if picture_data:
        frames, total, upright = _keyframes(picture_data)
    else:
        upright = bool(frames) and frames[0][1].height > frames[0][1].width
    if job.get('url') and not frames:
        warnings.append('The platform gave only the words of this video. Its pictures were NOT seen: say so, and do not describe what it shows.')
    sheets = _contact_sheets(frames, upright, output) if frames else []
    audio_coverage = 'captions from the platform (' + str(language) + ')' if cues else 'not transcribed'
    if not cues and job.get('transcribe', True):
        sound_data = load(sound) if sound else picture_data
        if sound_data:
            try:
                cues, audio_coverage, language = _speech(sound_data, TRANSCRIBE_SECONDS)
                source_kind = 'local speech recognition' if cues else None
            except ModuleNotFoundError:
                warnings.append('Local transcription unavailable. The pictures do not establish spoken content; do not invent a transcript.')
    transcript, shortened = _transcript_text(cues)
    if shortened:
        warnings.append('The transcript was shortened evenly to stay small. Ask for a time range (startSeconds, durationSeconds) to read any part in full.')
    return dict(mode='overview', title=title, totalSeconds=total, sheets=sheets, transcript=transcript, transcriptSource=source_kind,
                language=language, audioCoverage=audio_coverage, warnings=warnings,
                coverage=f'{len(frames)} moments chosen across the whole video where the picture changes most, shown on contact sheets with their times. Motion between them was not seen; ask for a time range to look closer.')


if __name__ == '__main__':
    try:
        job = json.loads(sys.argv[1])
        print(json.dumps({'ok':True,**(overview(job) if job.get('mode') == 'overview' else inspect(job))},ensure_ascii=False))
    except Exception as error:
        # Remote extractor errors may contain signed URLs. Never forward them.
        category = 'runtime-dependency' if isinstance(error, ModuleNotFoundError) else 'platform-access' if type(error).__name__ == 'DownloadError' else 'unsupported-media' if isinstance(error, ValueError) else 'decode-failed'
        print(json.dumps({'ok':False,'category':category,'detail':'Could not inspect this media. The platform may require login or block downloads, the runtime may be unavailable, or the file exceeds supported limits. Attach the video (up to 200 MB) in HUB and ask again. No video/audio was observed.'}))
        sys.exit(1)
