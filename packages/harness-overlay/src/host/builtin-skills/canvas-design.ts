import type {BuiltinSkill} from "./index.ts";

export const canvasDesign:BuiltinSkill={
  name:"canvas-design",
  title:"Canvas design",
  icon:"paintpalette",
  summary:"Designs a finished poster, cover, card or print as a picture or PDF and sends it to your phone.",
  example:"Make an A3 poster for my garage with a mountain road at dusk",
  description:"Use when the user wants a finished, still design as a picture or PDF: poster, cover, invitation, card, label, wallpaper, print, social post, one-page graphic. It sets an idea first, draws it, looks at the result and corrects it. Not for a chart or a tool to use in the chat, an app or website, a photo of something real, a 3D object, or changing a photo of a person.",
  requiredTools:["write","pwsh","read_image","hub_send_file"],
  content:String.raw`# Canvas design

Make one still piece that looks designed by a person who cares, not generated. That comes from a clear idea, few means used precisely, and correcting what you see. It does not come from more effects.

## 1. Understand the job

You need: what it is for, the exact words that must appear, size or format, and where it will hang or be shown. Take sensible values for whatever is missing and say which:
- Poster: A3 upright, PDF for print and PNG to look at.
- Phone wallpaper: 1290 by 2796 pixels, calm in the upper third where the clock is.
- Square post: 1080 by 1080. Upright post: 1080 by 1350. Story: 1080 by 1920.
- Card or invitation: A6. Label: the size of the thing it goes on.

Ask only when the words themselves are missing (a date, a name). Never invent a date, address, price or quote.

If it is for the user's own room, brand or project, look once with hub_knowledge_search for colours, names or things they dislike.

## 2. Decide the idea

Write four lines for yourself before you draw anything:
- The idea in one sentence: what someone should feel or notice first.
- The one main element and where it stands. It takes up most of the attention, often half of the area or more.
- The colours: a ground, one main colour, one accent, with hex values. More only with a reason.
- The type: one family, or two that differ clearly, and at most three sizes.

Look for the idea in the subject, not in its symbols. A concert is not a microphone, coffee is not a steaming cup. What does it feel like, what shape does it make, what would someone who knows it well recognise? A map line, a waveform, the section through a machine, the light at a certain hour.

Do not copy an existing poster, cover, logo, character or the recognisable manner of a living artist. When the user names one as a wish, take the general direction (flat shapes, heavy grain, much empty space) and make your own.

Tell the user the idea in one sentence, then go on. Do not wait for approval, a first version is quicker to judge than a description.

## 3. Draw it

Write one HTML file with the design as inline SVG or CSS, in a new folder in the working directory. Everything inside the file: no links, no scripts from the web.
- Set the page to the exact size. For print use millimetres and an @page rule with the same size and no margin.
- Build on a grid: outer margin about a fifteenth of the short side, and the same few distances everywhere.
- Repeated shapes are computed by a small script in the page with a fixed seed, so every version is the same until you change it.
- Fonts: use ones that Windows has (Segoe UI, Bahnschrift, Georgia, Cambria, Consolas, Sitka, Gabriola) and name a fallback. Bahnschrift has narrow and wide cuts, which is good for posters.
- Turkish letters (ç ğ ı İ ö ş ü) must exist in the chosen font. Write capitals yourself, because automatic capitals turn i into I.
- Text is real text, large enough for its distance: on an A3 poster nothing under 9 mm for what has to be read from across a room.

Then render it with Edge, which is on the PC. In PowerShell, with the folder as workdir:

    $edge = Join-Path ([Environment]::GetFolderPath('ProgramFilesX86')) 'Microsoft\Edge\Application\msedge.exe'
    $page = ([Uri](Resolve-Path 'design.html').Path).AbsoluteUri
    $own  = Join-Path $env:TEMP 'hub-canvas-edge'
    $png  = Join-Path (Get-Location) 'design.png'
    Start-Process $edge -Wait -ArgumentList '--headless=new','--disable-gpu','--hide-scrollbars',"--user-data-dir=""$own""",'--window-size=1080,1350','--force-device-scale-factor=2',"--screenshot=""$png""","""$page"""

For a PDF, replace the last options with --no-pdf-header-footer and --print-to-pdf with the full path of the PDF. The window size is in CSS pixels: 1 mm is 3.78 pixels, so A3 is 1123 by 1587. Use a scale factor of 2 or 3 for a sharp picture. Check that the file exists and is new before you go on.

## 4. Look at it

Open the picture with read_image and look at it as a stranger would. Never send a design you have not seen.
- What do you see first? If it is not the main element, something else is too loud.
- Make it small in your mind, the size of a stamp. Does it still work?
- Go along the four edges: is anything cut off, touching or nearly touching?
- Read every word letter by letter, with accents and Turkish letters.
- Do lines that should align really align? Are gaps that should be equal equal?
- Is the text clearly readable on its ground everywhere?

## 5. Correct it

Do at least one more round. Improve what is there instead of adding: move, enlarge, remove, align, reduce colours. If an element does not serve the idea, take it out. If after three rounds it is still weak, the idea is the problem. Go back to step 2 with another one.

## 6. Send it

Send the PNG with hub_send_file, and for print also the PDF. Say in one or two sentences what the idea is and which values you chose yourself. Keep the HTML file, so that "make the title bigger" is a small change and not a new design.

When the user wants a series, keep grid, type and colours, and change the main element.

## What goes wrong

- Everything centred, everything the same size.
- Purple-blue gradients, glowing edges, glass panels, stock icons, floating dots without a reason.
- Three typefaces and six colours.
- Text laid over a busy area.
- Decorative small print with invented numbers and words.
- A description of how good it is. Let the picture speak.

## Example

User: "Make an A3 poster for my garage with a mountain road at dusk."
Idea: the road is one thick, unbroken line that climbs from the lower left and gets thinner until it disappears behind the last ridge. Main element: that line, in warm white. Ground: four ridges in darker and darker blue, #0E1420 to #2B3A55. Accent: one small red rear light, #E5402A, two thirds of the way up. Type: none, because the user asked for none.
First look: the light sat in the centre and made it look like a target. It moved to the upper right, the second ridge became lower, and the line became thicker at the bottom. Then it was sent as PNG and PDF.
`};
