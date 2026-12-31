# Reviewing iPhone screens without a Mac

The HUB machine has no screen, and the app is built on GitHub's macOS runners.
Every UI change to the iPhone app goes through this loop before it is called done.

## The loop

1. Commit the change, then push it to the scratch branch for a fast run:

   ```sh
   git push --force publish HEAD:codex/ios-native-screens
   ```

   `Native iPhone screens` builds for the simulator, runs the UI tests on fixtures,
   and uploads every captured screen as a PNG (artifacts `HUB-native-screens-<group>-<sha>`).
   The full check on `codex/ios-native-workspace` uploads the same artifact.
2. Fetch the screens. The script waits for the run to finish:

   ```sh
   node mobile/scripts/fetch-screens.mjs
   ```

   PNGs land in `mobile/build/screens/<sha7>/`, named `<test>--<capture>.png`.
3. Look at every screen the change touches, and at the screens before the change
   (fetch the previous commit's SHA). Review them against the checklist below and,
   when there is one, the approved mockup.
4. Ask a second reviewer with no shared context (a fresh subagent) to grade the same
   PNGs against this checklist. Fix what either review finds, then go back to step 1.
5. When the screens pass, push to `codex/ios-native-workspace` for the full check.

A new screen or state needs a `capture("…")` in `HubWorkspaceUITests.swift` and fixture
data for it, or it cannot be reviewed. Cover the empty, loading, running, failed, long-text
and large-type states the change can show.

## Checklist

What the owner dislikes about the app today: it is clunky, looks "AI-sloppy", feels slow
like a website loading content, and file/media input is poor. Each screen is checked
for these first.

- **Calm.** No glow, pulsing, gradients behind text, or decoration that carries no
  information. One accent colour per screen. The knowledge graph stays quiet.
  Two things do move, at the owner's wish: the typing bubble, and the light at the
  bottom while HUB works in the open chat. Both stand still with Reduce Motion.
- **One primary action.** It is obvious what to do next; secondary actions are smaller
  or in a menu. No two controls do the same thing.
- **No duplicate or filler text.** No status shown twice, no labels that repeat the
  title, no implementation words (model ids, session ids, tool names) in normal flows.
- **Hierarchy.** At most three text levels. Titles, body and secondary text are
  distinguishable at a glance. Body text is at least 15 pt.
- **Spacing and alignment.** Elements share left edges, spacing is consistent
  (multiples of 4 pt), and nothing is cramped against the screen edge or safe area.
- **Native feel.** System controls, SF Symbols, standard back navigation; every page
  slides in from the right with a back button. Touch targets are at least 44 pt.
- **Content first, instantly.** Cached content shows immediately; no blank screen,
  spinner or skeleton where data already exists locally.
- **States.** Empty states say what to do; errors say what happened and offer a retry;
  long titles truncate cleanly; nothing overlaps the keyboard or home indicator.
- **Input.** Attaching files, photos and camera input is one tap away, and attachments
  show as clear previews that can be removed.

## Honest labels

Simulator screenshots are not physical-device acceptance. Push notifications, Live
Activities, real camera/microphone, keyboard feel and performance on the phone are
marked "simulator only" until the owner confirms them with screenshots from his iPhone.
