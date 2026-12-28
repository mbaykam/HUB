# PC control everywhere

Some screens on Windows are closed to normal programs, and HUB is one. Without
help the picture on the iPhone stops at them, or taps do nothing:

- the permission prompt ("Do you want to allow this app to make changes?"),
- the lock screen and its password or PIN,
- the Ctrl+Alt+Del screen,
- windows of programs that run as administrator, such as Task Manager.

Two small programs open them for PC control. The iPhone app needs no change.

## Turn it on, once

On the PC, in HUB's source folder:

```powershell
powershell -ExecutionPolicy Bypass -File scripts\admin-hands\install.ps1
```

Windows asks for permission once. That one prompt has to be answered at the PC,
or with a remote desktop program that shows such prompts. To turn it off and
delete everything, run the same command with `-Remove`.

## What it does

`hub-permission` runs as Windows itself, because nothing else can open those
screens. HUB starts it when one comes up while you look at the PC, and it ends
seconds after you stop. `hub-hands` runs with administrator rights while you
control the PC and clicks in administrator windows. Both answer HUB on this PC
only, not the network, and keep no record of what is shown or typed.

Another program that runs under your Windows account could pretend to be HUB and
use them, also to answer a permission prompt. The assistant is not connected to them.

## What still does not work

- After a restart, until you have signed in to Windows: HUB is not running yet.
- Pressing Ctrl+Alt+Del from the iPhone: Windows accepts it only from a real keyboard. Ctrl+Shift+Esc opens Task Manager.
- Content that an app or Windows itself protects from being copied, such as some films: that part stays black.
- After a Windows Remote Desktop window to the PC was closed: the session then has no screen.
