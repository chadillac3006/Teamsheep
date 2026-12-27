# Following PocketTS

Teamsheep is a port of [PocketTS](https://github.com/KorppuJauho/pocketts) (GPL-3.0) to iPhone. PocketTS keeps changing, so
this file records how far Teamsheep has caught up.

Reviewed up to: v1.11.1

How it stays current:

1. A workflow (`upstream-watch`) checks PocketTS's latest release every day. When it is newer than the version above it
   opens an issue here with PocketTS's release notes and a checklist. Nothing is changed in the app by itself.
2. The new things are looked at one by one, ported if they make sense on iPhone, and tracked in `PARITY.md`.
3. A change only reaches a release build when the whole test run passes on that exact commit (the release workflow
   refuses to publish otherwise). Work in progress stays on `main` as ordinary CI builds, which are not releases.
4. When everything in a PocketTS release has been looked at, "Reviewed up to" above is raised to that version.
