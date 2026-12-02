# LiquidTube

Theos tweak injected into a decrypted App Store **YouTube** IPA (`com.google.ios.youtube`, base pinned at
21.46.3). Personal sideload only, same shape as its siblings [[LiquidTok]] and [[LiquidBird]] — not a kit
app (no `ci/app.env`), so `.github/mac/setup.sh` won't touch it. The repo was made with gi-os/ios-certs'
**New repo** workflow, which also gave it the signing secrets.

## Goals
A YouTube with no Shorts and a layout that works on the iPhone Duo. The layout list is the two
"fixing YouTube on iPhone Duo" videos by Zach (x.com/ZachColem, Nov 2026), each a set of switches from "as
shipped" to "fixed"; the real app is edited, so the Home feed, sign-in and Premium stay.

1. **No Shorts** (done, first pass — `Shorts.x`): the Shorts tab, Shorts shelves and cells in feeds, and
   starting up in the Shorts player. Not yet: the Shorts chip in search, the Shorts tab on a channel page,
   and a Short opened from a link or notification (still plays in the Shorts player).
2. **Home tab** (in the strip: rail, toolbar and search, from measured frames — `Bar.x`; the section tabs
   beside the logo, the shelves and the portrait bar not started). Tab bar: the system tab bar instead of YouTube's own (a rail on the trailing
   edge in landscape, a labeled bottom bar in portrait); Subscriptions as its own tab instead of a chip in
   the header; Create out. Feed: the logo row's buttons into a system toolbar, search as a button under the
   tab bar; the section tabs (Home, Music, Live, More) on the logo's line; the scroll bar at the screen
   edge. Shelves: scroll to the screen edge under the tab bar; inset matching the feed's margin; cards
   exactly half a feed column wide (13pt short as shipped); the "…" button on the card's edge, not
   overhanging. Portrait: the title row beside the clock, not below it. Cover screen: the same. Everywhere:
   the products strip under a video on one inset, like the chapters strip.
3. **Watch screen** (the actions in the strip, first pass — `Watch.x`; the rest not started). Cover, page: the status bar as a strip across the top instead of a
   column over the video; the channel (avatar, name, Join, bell) in that strip, tinted with a blur of the
   video; the details line on the actions' row; actions as pills; the progress bar full width. Cover,
   fullscreen (both ways round and upright): controls clear of the rounded corners and the camera hole, the
   video against the flat hinge edge. Unfolded: the actions in the side bar where the tabs sit; the web's
   two-column layout (video, title, channel row and related grid on the left, comments on the right); the
   description opening in that right column in place of comments. Fullscreen morphs open and shut instead
   of a jump cut. Upright fullscreen: the products chip clear of the time chip and styled like it. Half
   folded: the video above the fold, the controls below.

Switches are in `NSUserDefaults` (keys in `LiquidTube.h`), on by default, read at launch; no settings
screen yet.

## Layout
- `LiquidTube.h`   switch keys; runtime-messaging helpers that check a selector's return type first (so a
  dropped or changed selector is a no-op, not a crash). They call `-respondsToSelector:` before reading
  the method: YouTube's protobuf models (`YTI*`) add their accessors lazily.
- `Shorts.x`       the Shorts removal: `-setRenderer:` on `YTPivotBarView` and the Duo's
  `YTFloatingPivotBarView` (FEshorts out of the bar's model, and FEuploads with the bar fixes; the Duo's
  tabs are icon-only renderers), `YTIElementRenderer -elementData` (Shorts shelves and cells draw nothing; watch
  history keeps its Shorts), `YTAsyncCollectionView -cellForItemAtIndexPath:` (the emptied shelf cells
  deleted, so no gap), `YTShortsStartupCoordinatorImpl -evaluateResumeToShorts`
  (`YTShortsStartupCoordinator` before 21.46). `LTBFilterSummary` counts
  what each has done, for the layout copy.
- `Bar.x`          the strip beside the Duo's status bar (the window's right safe area, 84pt, folded
  466x678 and unfolded on its side 951x669). YouTube's bar there is `YTFloatingPivotBarView` (the view of
  `YTPivotBarViewController`: 52x208, 8pt left of the strip's centre, foot on the bottom safe area; it
  slides off the right edge while a video is open), not `YTPivotBarView`. Ours is one view inside it, over
  it: a glass rail (Home, Subscriptions, You; no Shorts, no Create), a round search button under it, and
  a glass toolbar of the header's other buttons under the status bar's column (138pt down unfolded, 188 on
  the cover screen, where the camera sits above the clock; read off the reference frames). All of it is drawn from
  YouTube's own controls and taps them: `YTPivotBarItemView` (`-pivotIdentifier`, `-selected`, `-doTap`),
  the `YTQTMButton`s in the topmost `YTRightNavigationButtons` (search is
  `id.ui.navigation.search.button`), and for Subscriptions the Home page's "Subs" section tab (a
  `YTTabButton`, `id.ui.tab.ATTRIBUTE_FILTER_TYPE_BROWSE_FEED_SUBSCRIPTIONS.button`). YouTube's bar's
  subviews and the header's button row go clear but still lay out. Unfolded and upright (669x951, no strip, the status bar
  82pt across the top) YouTube's bar is 52pt tall along the bottom, and ours there is a labeled glass bar
  with search beside it; the header keeps its other buttons. Other devices keep YouTube's bar.
- `Header.x`       the Home page's section tabs beside the logo: the `YTHomeTabTitlesView` that
  `YTHeaderContentComboView -enableSubheaderBarWithView:` is handed is kept as a subview of that page view
  and laid over the header's row, right of `id.youtube.logo`; the page is never told it has a subheader, so
  its own inset and scroll sums come out for one row. Only with the side strip, the logo's page and the
  section tabs; logs what it decided. **The tabs must not go inside `YTHeaderView`**: it belongs to another
  view controller, YouTube adds the tabs' view controller as the page's child, and UIKit throws at launch
  (builds 300011 and 300012 did).
- `Watch.x`        the watch page's actions in the strip: a glass rail on the tab rail's line, one button per
  action of YouTube's row (`id.video.non_scrollable_action_bar` in the details list under the player:
  `id.video.like.button`, `.dislike.`, `.share.`, two `id.elements.button`), each tapping YouTube's own
  through its Texture node; YouTube's row goes clear meanwhile. Hooked on `YTWatchSingleItemView` (the view
  of `YTWatchViewController`), re-synced twice a second while the page is on screen. Only with the strip
  and while that row is on screen.
- `Sideload.x`     sign-in under our own bundle id (`com.gios.liquidtube`), after PoomSmart's IAmYouTube
  (MIT; follow its current Tweak.x, not the stale copy in YouTube Plus's repo): the bundle id answered as
  YouTube's to every caller (`NSBundle`, main bundle only; answering only YouTube's own code got Google's
  "can't confirm that it's safe" at sign-in), Google's SDK identity getters, `SSOClientLogin`'s source
  string, the SSO keychain group replaced with the one this copy really has, a Documents folder standing in
  for the app group, and `YTHotConfig`'s encoded-hacks context off. Not a toggle.
- `Debug.x`        the layout dump: view/VC hierarchy, the bar and player frames in window coordinates,
  the filter tally and `LTBLog`'s lines. Written to `Documents/LiquidTube/dumps/<launch>/NNN-reason.txt` at
  launch and whenever the screen changes or the header or bar moves (one folder per launch, five kept;
  `scripts/pull_dumps.sh` reads them over USB), and
  copied to the pasteboard by a four-finger long press (three is the Duo's system copy/paste). A
  diagnostic build (workflow input `dump_url`) also POSTs it to `scripts/dump_receiver.sh` on the Mac mini.
- `LiquidTube.plist`  bundle filter (`com.google.ios.youtube`).
- `scripts/verify_ipa.py`  the trust gate: the base IPA is a decrypted build from a stranger's archive.org
  upload, so before anything is injected this checks it's still Apple's — every Mach-O carries its App
  Store CMS signature chained to Apple Root CA, every unencrypted page (and the header, as it stands or with
  cryptid restored) hashes to the code directory, every sealed resource is unchanged and nothing unsealed was added. The
  decrypted `__TEXT` itself can't be checked (Apple hashed it encrypted). `build.sh` runs it; it needs
  macOS (`/usr/bin/openssl`, the system root keychain).
- `scripts/check_hooks.sh`  says which hooked classes and methods the base really has (ObjC metadata, via
  `objc_dump.py --names` and `objc_find.py`); `build.sh` prints it on every build without failing on it.
  Keep its `HOOKED` and `METHODS` lists in step with the `%hook` lines. The workflow inputs `find_classes`,
  `find_selectors` and `dump_classes` (regexes) also list matching class names, method implementers and
  full method lists in the build log: class discovery without the IPA on this machine.
- `scripts/patch_duo.sh`  on the verified base IPA: raises the linked SDK to 27.1 if YouTube is below it
  (`vtool`, the iPhone Duo full-edge layout), prints the Info.plist keys the layout work depends on, and
  bumps `CFBundleVersion` per run, or iOS won't install a new build over the old one.
- `scripts/build.sh`   fetch the base IPA (`BASE_IPA_URL`, default the pinned archive.org copy, held to
  its SHA-1), **verify it**, check the hooks, patch it, `make package`, inject with `cyan`. Output
  `out/LiquidTube.ipa` (unsigned).
- `.github/workflows/build.yml`  job `ipa`: the pipeline on macOS runners (unsigned, no secrets); job
  `sign`: ad-hoc signs it (`fastlane/Fastfile`, match certs from gi-os/ios-certs) as `com.gios.liquidtube`
  for every registered device, strips app extensions, uploads `LiquidTube-adhoc` encrypted, deletes the
  unsigned artifact. Never a public release.
- `scripts/install_usb.sh [run-id]`  on the MacBook (or any Mac with an artifact key and Xcode): downloads
  a run's `LiquidTube-adhoc`, decrypts it and installs it on the iPhone plugged in, with `devicectl`. No
  tunnel. The default way to install from the work MacBook.
- `scripts/install_link.sh [run-id] [minutes]`  serves a run's `LiquidTube-adhoc` as a tap-to-install link
  (Cloudflare quick tunnel, random path, stops after 20 min), for when the iPhone isn't at the Mac: the
  Mac mini's way. With no run id it takes the latest successful run on `main`. Send Giovanni the link.
- `scripts/decrypt_artifact.sh <dir>`  what both use: the signed IPA is uploaded encrypted with a one-time
  key, itself encrypted once per Mac. The Mac mini opens it with `~/.config/liquidbird/artifact-key.pem`
  (LiquidBird's pair, `artifact-key.pub.pem`), the MacBook with `~/.config/liquidtube/artifact-key.pem`
  (`artifact-key.laptop.pub.pem`). A private key never leaves its Mac; a new Mac gets its own pair and a
  line in the workflow's encrypt step.
- `scripts/pull_dumps.sh [dest]`  on the MacBook: copies the layout dumps off the plugged-in iPhone into
  `out/dumps/<time>/`. How layout work gets its real frames: ask Giovanni to open the screens, then pull.
- `scripts/dump_receiver.sh [minutes]`  on the Mac mini: write-only receiver for a diagnostic build's layout
  dumps behind a quick tunnel; prints the `dump_url` to build with
  (`gh workflow run build.yml -R gi-os/LiquidTube -f dump_url=<url>`). Dumps land in `/tmp/ltb-dumps`.
- `scripts/register_link.sh [minutes]`  on the Mac mini: one-time link that captures a new device's UDID;
  then `gh workflow run build.yml -f udid=<udid> -f device_name=<name>` registers it and re-signs.
- `scripts/objc_dump.py` / `objc_find.py` / `objc_dis.py`  (shared with the siblings) read class/metadata
  and disassembly out of the app's executable and frameworks, for finding and confirming class names
  without FLEX.

## Rules
- Class names come from the public YouTube tweaks (PoomSmart's YouTubeHeader, YTNoShorts, YouTube Plus,
  IAmYouTube) and must be confirmed against the pinned base: `check_hooks.sh` in the build log, then FLEX
  (`build.sh --flex`, or run the workflow with `flex`) or `Debug.x`'s dump for anything unsure. Prefer
  accessibility labels/identifiers over private class names where it's a view; they survive app updates.
  Read those tweaks for hook points only; none is copied (YouTube Plus has no license).
- Measured on the Duo, unfolded on its side (951x669, content column 867 wide): `YTHeaderView` 867x58 (logo
  `id.youtube.logo` 129x48 at 0,5; button row 128x40 at 731,14), then `YTSubheaderContainerView` 867x48
  holding the section tabs (`YTTabTitlesView` > `YTTabScrollingView` > `YTTabButton`s), the feed's
  `YTAsyncCollectionView` inset 106 from the top, two columns of 411 with 16 margins and a 12 gutter. The
  frosted top bar behind them is 951x106. Folded upright the column is 382 wide.
- YouTube's feed and watch page are server-driven elements drawn by Texture (`YTIElementRenderer`,
  `_ASDisplayView`), not plain UIKit. Change layout only from real frames (the dumps,
  `scripts/dump_receiver.sh`), never by guessing from screenshots.
- Guard every iOS 26 API with `if (@available(iOS 26, *))`. Deployment target stays 15.0.
- Every hook on one of YouTube's classes lives in its own `%group`, `%init`ed in `%ctor` only if
  `objc_getClass` finds the class (a nil class crashes at launch).
- No global hooks on `UIView -layoutSubviews`; too hot.
- Never change the order of subviews (`bringSubviewToFront:` and the like) from a layout pass: it asks
  for another layout, YouTube's layout puts its own views back on top, and the app freezes (build 300013).
  Draw over with `layer.zPosition` and hand touches on with `-hitTest:`. Anything run from layout carries a
  runaway stop (300 calls in a second).
- Never move a view that has its own view controller into another view controller's view: UIKit's
  hierarchy check throws when YouTube next adds the child. Lay it over, from the common parent's view.
- A build can't be tried before it's on Giovanni's phone, so `LTBSafeMode` (Debug.x) is the net: a build
  that dies within 12 seconds of launch twice running keeps only its proven switches on (`LTBOn`). When a
  new fix has run on the device without trouble, add its key to the proven ones there. If a build still
  can't be opened, `scripts/install_usb.sh <run-id>` puts back an older run's.
- Never commit IPAs, decrypted binaries, or signing certs. `.gitignore` covers them. The base IPA is never
  committed or re-released — `build.sh` fetches it.
- The repo is public (free macOS minutes), so the signed IPA goes up encrypted (see `install_link.sh`).
  Signing secrets (synced from gi-os/ios-certs) go only to the `sign` job, which runs no third-party code.

## Commands
- `make package FINALPACKAGE=1`   builds `packages/*.deb`
- `./scripts/build.sh`            end to end, output `out/LiquidTube.ipa` (verifies the base IPA first)
- There's no PR check (not a kit app); validate a branch with
  `gh workflow run build.yml -R gi-os/LiquidTube --ref <branch>` and watch with `gh run watch`.
