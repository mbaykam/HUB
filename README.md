<p align="center">
  <img src="docs/assets/hub-banner.svg" alt="HUB: your own assistant, on your own PC" width="1000">
</p>

<p align="center"><strong>A personal assistant that lives on your own Windows PC and in your iPhone.</strong><br>
Talk to it, show it things, let it work on the PC, and it remembers what matters to you.</p>

<p align="center">
  <a href="https://github.com/mbaykam/HUB/actions/workflows/check.yml"><img src="https://github.com/mbaykam/HUB/actions/workflows/check.yml/badge.svg" alt="Source checks"></a>
  <a href="https://github.com/mbaykam/HUB/releases/latest"><img src="https://img.shields.io/github/v/release/mbaykam/HUB?style=flat-square&label=release&color=8fa62e" alt="Latest release"></a>
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-Apache--2.0-555558?style=flat-square" alt="Apache 2.0"></a>
</p>

<p align="center">
  <a href="#get-started">Get started</a> &nbsp;·&nbsp;
  <a href="docs/README.md">Documentation</a> &nbsp;·&nbsp;
  <a href="CHANGELOG.md">What is new</a> &nbsp;·&nbsp;
  <a href="README.tr.md">Türkçe</a> &nbsp;·&nbsp;
  <a href="https://github.com/mbaykam/HUB/issues">Report an issue</a>
</p>

<table>
  <tr>
    <td align="center" valign="top" width="33%">
      <img src="docs/assets/iphone-home.webp" alt="Home with stocks, the next event, to-dos, model usage and current work" width="260"><br>
      <strong>Home</strong><br>
      <sub>Your day at a glance. Ask the assistant to add, change or remove a tile.</sub>
    </td>
    <td align="center" valign="top" width="33%">
      <img src="docs/assets/iphone-camera.webp" alt="A live camera call with labels, a path and a crossed-out port drawn on a router" width="260"><br>
      <strong>Live camera</strong><br>
      <sub>Point the camera at something. The assistant marks what it means, right on the picture.</sub>
    </td>
    <td align="center" valign="top" width="33%">
      <img src="docs/assets/iphone-brain.webp" alt="A Brain search showing matching notes and the notes they are linked to" width="260"><br>
      <strong>Brain</strong><br>
      <sub>Search your notes and chats, and walk from one idea to what it is linked to.</sub>
    </td>
  </tr>
  <tr>
    <td align="center" valign="top" width="33%">
      <img src="docs/assets/iphone-pc.webp" alt="The PC screen on the iPhone during a voice call while the assistant clicks and types" width="260"><br>
      <strong>Your PC</strong><br>
      <sub>Watch the assistant work on the PC while you talk to it, or take control yourself.</sub>
    </td>
    <td align="center" valign="top" width="33%">
      <img src="docs/assets/iphone-projects.webp" alt="A project chat with a finished thread: its card, its result and the small app it made" width="260"><br>
      <strong>Projects</strong><br>
      <sub>Bigger tasks get their own threads, and the results come back to the main chat.</sub>
    </td>
    <td align="center" valign="top" width="33%">
      <img src="docs/assets/iphone-3d.webp" alt="A 3D box with its lid taken off, with sliders for its sizes" width="260"><br>
      <strong>3D objects</strong><br>
      <sub>Describe a part, change its sizes, take it apart and export it for printing.</sub>
    </td>
  </tr>
</table>

<p align="center"><sub>Pictures from the iPhone simulator with made-up data.</sub></p>

## What it does

- **Talk.** Voice calls in English and Turkish, with your words on the screen as you speak. The assistant has the same tools in a call as in a chat.
- **Remember.** Notes, chats and files become linked Markdown notes in a folder on your PC, which you can also open in Obsidian. Your original chats are never rewritten.
- **Work on the PC.** It opens programs, clicks, types and handles files. It is told to ask before it deletes, shares, sends or buys.
- **Show.** A map with a route, a chart, things to scale or steps with pictures appear beside the answer when they say it better than words.
- **Research.** It searches and reads pages, and checks its claims against what it read. You can open the page it is reading, live.
- **Plan.** Calendar, birthdays, reminders and to-dos. Scheduled tasks run by themselves.
- **Keep things.** Notes you can type, speak or draw. Files, recordings and documents are searchable by what is inside them.
- **Learn skills.** After work that is likely to come back, it saves how it was done, tells you, and lets you take that back.
- **Choose the model.** A mode is a model with its own instructions, such as a smart one and a fast one. Pick one in any chat.
- **Back up.** HUB copies its data once a day. A second copy, locked with a code only you keep, can go to your iCloud.

## Get started

**What you need:** a Windows PC that stays on, and an account with at least one
model provider, or a model that runs on your PC.

1. **[Download HUB for Windows](https://github.com/mbaykam/HUB/releases/latest)** and install it.
2. Connect a model in Settings.
3. Follow the [setup guide](docs/setup.md) for voice, memory and reaching HUB from your phone.

HUB is made for its maintainer's own daily use and shared as it is. The basic
chat works after step 2. Voice, memory and phone access need extra setup by hand.

**The iPhone app is not in the App Store.** Its source is in [`mobile/`](mobile/README.md),
and you can build it with your own Apple developer account. Without it, you can
use the older web app that comes with HUB. New features go into the iPhone app.

<details>
<summary><strong>Run it from source</strong></summary>

Install [Node.js 24+](https://nodejs.org/), Git and pnpm **11.7.0**, then:

```sh
git clone --recurse-submodules https://github.com/mbaykam/HUB.git
cd HUB
pnpm install --frozen-lockfile
pnpm run harness:stage
pnpm start
```

Before a change is sent in, run `pnpm typecheck` and `pnpm test:desktop`.
See [Contributing](CONTRIBUTING.md).

</details>

## How it fits together

```mermaid
flowchart LR
    Phone[iPhone app] <-->|your own HTTPS address| HUB[HUB on your PC]
    HUB <--> Models[Models you choose]
    HUB <--> Memory[Notes and chats on the PC]
    HUB --> Tools[Browser, PC control, files, 3D]
```

## Your data

Chats, notes, files and memory are stored on your PC. Some things leave it, because they have to:

- What you write, and what tools find, goes to the model provider you chose.
- If you choose Soniox for speech recognition, call audio and the words the assistant speaks go to Soniox. Recognition can also run on the PC.
- Web searches and pages go to the sites involved.

Anyone who can sign in to your HUB can use your PC through it, so keep its address
behind a sign-in. More in [Security and private data](SECURITY.md).

## Good to know

- The PC has to stay on for calls, reminders and scheduled work.
- Windows permission screens, the lock screen and administrator windows need two small extra programs, installed once ([how](docs/pc-control-everywhere.md)).
- How fast and how good the answers are depends on the model you choose.
- Only Windows is released and tested. There are no Mac or Linux downloads.

## Credits

Made and maintained by **[Mete Baykam](https://github.com/mbaykam)**. HUB started from
[Minke](https://github.com/lencx/Minke) by lencx and runs on
[DeepSeek Harness](https://github.com/deepseek-ai/deepseek-harness), with voice built on
[Pipecat](https://github.com/pipecat-ai/pipecat). [All sources](docs/sources.md) ·
[Contributors](https://github.com/mbaykam/HUB/graphs/contributors)

Licensed under [Apache 2.0](LICENSE). Other components and models keep their own
licenses: [NOTICE](NOTICE) and [license notices](resources/licenses/).
