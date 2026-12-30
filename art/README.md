# Exercise drawings

The drawings the watch shows. Everything in this folder is licensed under
[CC BY-SA 4.0](https://creativecommons.org/licenses/by-sa/4.0/) (full text in [LICENSE](LICENSE)). The code of
the project stays under the [MIT license](../LICENSE).

## Sources and credits

| Set | Used here | Credit |
|---|---|---|
| [Workout Guide](https://github.com/bryllim/workout-guide), commit `aac5992` | 81 drawings, up to 3 poses each | © 2026 [Bryl Lim](https://bryllim.com), CC BY-SA 4.0. Part of it is adapted from [Everkinetic](https://github.com/everkinetic/data) (Greg Priday), CC BY-SA 4.0; which frames is recorded in that project's `packages/workout-guide/manifest.json` |
| [Open Exercise Art](https://github.com/AlexMollard/Open-Exercise-Art), commit `8d996e2` | 10 drawings, one pose each | Open Exercise Art / Alex Mollard, CC BY-SA 4.0. Its drawings are AI-generated, then reviewed by its author |
| `own/` | Band dislocates, 90/90 hip switches, Short foot | Made for this project, CC BY-SA 4.0. Band dislocates is adapted from Workout Guide's arm circles, with a band added. The other two are drawn from written descriptions. No professional has reviewed the three |

## Changes made

`tools/make_art.py` makes `png/` from those sets:

- only the line art is kept, white on black;
- the poses of one drawing are cropped together and scaled to fit 300 × 200 pixels;
- lines are thickened or thinned to about the same width in every set;
- the result is stored as a PNG in 16 greys.

## Add a drawing

1. In [`watch/drawings.json`](../watch/drawings.json), add the exercise's name exactly as the program writes it,
   with `<set>/<drawing>`: `workout-guide/<folder of its assets>`, `open-exercise-art/<file name in png/>` or
   `own/<name>`. For an exercise that should have no drawing, add its name to `without` instead; the watch keeps
   its usual screen.
2. For a drawing of your own, put its poses in `own/<name>-1.png`, `-2.png`, `-3.png`: white lines on black,
   grey levels, any size.
3. Run `mise run art` (it downloads the two sets into `build/art-sources`) and commit `art/`. Credit a new
   source in the table above, and update the counts.
4. Install the app on the watch again: drawings are part of the app and do not come with a synced plan.

`mise run test:program` fails when an exercise of the shipped programs is in neither list.
