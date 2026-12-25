# Photos, files and the voice camera

## In the iPhone app

Tap **+** next to the message field for **Files**, **Photos**, **Take photo or
video** or **Paste**. Several can be picked at once, up to eight for one message
and 200 MB each. Each file starts to travel while you write, with its progress on
it. A lost connection goes on where it stopped, and a file that failed can be
tapped to try again. HEIC and very large pictures become JPEG. A video becomes a
smaller MP4; the app says so when only its beginning fits. A long paste becomes a
text file.

From another app choose **Share**, then **HUB**: files, photos, videos, a link or
text. The next chat you open offers to add them. During a call, **Share a file**
sends what you pick to the call at once.

HUB reads PDF (also scanned pages), Word, PowerPoint, Excel, OpenDocument, EPUB,
RTF, mail, HTML, zip and text in full, and writes down recordings of up to four
hours. When a file cannot be read, such as one with a password, the app says why.

## In the PWA

In the PWA Home or chat composer, tap the paperclip and choose **Photos** or
**Files**. Add a question, review the image previews or file chips, then send.
Remove an unwanted attachment before sending. If sending fails, the draft and
its attachments stay available to retry.

In the PWA you can attach up to eight items per message, with a 25 MB maximum per file.
The host's configured image limits also apply. Photos support JPEG, PNG, WebP
and GIF; convert HEIC photos to JPEG first. Images require a model with vision
support. Text, Markdown, CSV, JSON and log files provide bounded text previews.
PDF, DOCX and XLSX extraction uses the local document runtime when available.
Other file types retain their original bytes but have no automatic text preview;
an assistant must not claim to have read them.

Originals are saved in the vault's Attachments folder and associated with the
conversation archive. Uploading does not create a new brain note. Downloads
require HUB authentication and use opaque attachment receipts rather than local
file paths. Extracted document text is marked as untrusted source data.

## Show HUB something while talking

1. Start a voice conversation with your voice assistant, or open the PWA while your Telegram
   voice call is active.
2. Tap **Camera** and allow camera access. The rear camera opens first; use
   **Switch camera** if needed.
3. Optionally describe what HUB should do, such as reading a label or explaining
   a diagram. Tap the round shutter, then check the full photo. Choose **Retake**
   or **Send to HUB**. Taking a photo alone does not upload it.
4. Keep talking to your voice assistant. The share request queues in the same voice conversation,
   and native delegation gives HUB the actual image plus recent public context.
   Follow the background task and its result in the existing conversation/tasks.

The preview uses video only and owns no microphone tracks. Closing it releases
the camera, while the voice client keeps its separate audio connection. Each
confirmed send shares one image; there is no continuous video feed. Captured
photos preserve their aspect ratio and are JPEGs scaled to a maximum 2,048-pixel
edge. The preview fills the phone screen, showing the whole frame.

Camera permission requires a secure browser context, normally the HTTPS PWA.
If permission is declined, allow it in the browser's site settings and reopen
Camera. If upload or sharing fails, use **Retry sending** for that same photo;
the receipt prevents another task from being admitted for the same request.
Ending the call invalidates its camera ownership. Photos are never automatically
sent into a later call. HUB's admitted model must advertise image support; the
camera explains when a vision model is needed instead of pretending to analyze.

Automated acceptance covers real binary upload storage, native model-request
image delivery and browser camera/microphone simulations. Physical phone camera,
speaker echo and simultaneous Telegram/PWA behavior require device acceptance.
