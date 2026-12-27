# The iPhone app

The iPhone app is the main way to use HUB: calls, live camera, chats, projects,
notes, files, Brain and the PC screen. It is a client of the HUB on your PC and
does nothing without it. New features go into this app; the older web app stays
as it is.

It is not in the App Store. To use it, build it with your own Apple developer
account. You can prepare the project on Windows and compile it on GitHub's Macs:

- An unsigned simulator build needs no Apple account.
- A build for your own iPhone through TestFlight needs your own signing
  certificate, an App Store Connect app record and upload access.

Then open the app, enter the HTTPS address of your HUB and sign in.

See the [iPhone developer guide](../mobile/README.md) for commands, the cloud
build and the steps only the account owner can do. Building the app does not
change the HUB on your PC, its conversations or its settings.
