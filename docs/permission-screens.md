# Windows' own screens on the iPhone

Windows shows its permission prompt ("Do you want to allow this app to make
changes?") and its lock screen on a protected desktop. No normal program can see
or press anything there, HUB included. An optional small program shows them in
the PC screen of the iPhone app and passes the owner's taps and typing on.

## Turn it on, once

On the PC, in HUB's source folder:

```powershell
powershell -ExecutionPolicy Bypass -File scripts\permission-screens\install.ps1
```

1. Windows asks for permission. This one prompt has to be answered at the PC (a keyboard and screen, or a remote desktop program that shows such prompts).
2. A black window waits for a code. In the iPhone app, open the PC screen and tap **Connect this iPhone**.
3. Type the code from the iPhone into the black window.
4. When the window says that the code is right, tap **The PC says it is right** on the iPhone.

Running it again connects another iPhone in place of the first. To turn it off and delete all of it:

```powershell
powershell -ExecutionPolicy Bypass -File scripts\permission-screens\install.ps1 -Remove
```

## Whom the program trusts

It can say yes to administrator prompts, so it must not be a way in for others.
HUB runs as a normal program of the user. Any other program of that user can
replace HUB's files or read its memory, so no check on the PC can tell the real
HUB from a false one. The program therefore does not trust HUB at all:

- It answers one iPhone. That iPhone's key is made in its Secure Enclave and never leaves it.
- The phone and the program agree on new keys for every connection, from their two lasting keys and two that are used once. Everything is sealed (AES-GCM) and numbered, so a message cannot be read, changed, repeated or left out on the way.
- HUB passes the bytes on. It cannot read a picture or a typed password, and it cannot make a tap. The assistant's tools run inside HUB, so they cannot either.
- When connecting, both keys pass through HUB and could be swapped. The code is made from both keys, comes from the phone's own screen, and is typed into an administrator window that normal programs cannot type into. With a swapped key the code is wrong and nothing is kept.

And it does little:

- It is in Program Files, where only administrators can change it. Its keys can be read only by Windows and administrators.
- It works only on the protected desktop, never on the normal one.
- It ignores taps for the first 0.7 seconds after a prompt is on the phone, and taps that were meant for an earlier prompt.
- It opens no network port and writes no file or log while it runs.
- HUB starts it when such a screen comes up while the owner controls the PC. It ends seconds after the phone goes away.

## What it does not protect against

- Harmful programs that are already on the PC while it is installed. They could change the installer before the owner allows it.
- A program with administrator rights. It already has everything this could give.
- Somebody with the unlocked iPhone and access to HUB in the app.
- A program of the user can keep the line busy, so that the screen does not open on the phone. It learns nothing and can press nothing.
- A harmful program can still ask for permission, as always. Read what the prompt says before you allow it.

## How it is checked

`tests/permission-screens.test.mjs` runs on Windows with every desktop test and
uses the real program without touching the desktop. Prompts on the protected
desktop, a password prompt and the lock screen were tried on a throwaway Windows
machine (Windows Server 2025), because that needs test users and changed settings.
