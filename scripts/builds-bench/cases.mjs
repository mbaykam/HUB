/**
 * Twelve objects from simple to hard. `truth` is measured on the exported STEP
 * by check.py, never taken from the script's own report:
 *   parts n | [min,max]        separate solids
 *   size [a,b,c]               some solid has this box, in any orientation (tolerance 0.3, or the 4th value)
 *   holes {d, n, apart}        n parallel round holes of diameter d; apart = distances that must occur between them
 *   round {d, n}               n round outer faces of diameter d
 *   tilt degrees               a flat face leaning this much from the ground (tolerance 1)
 *   axes distance              two parallel axes on different solids at this distance
 *   moves hinge|thread|gears  the parts are moved as in use and must stay free, and must hold where they should
 *   made kind                  every reported part has this kind
 */
export const CASES = [
  {id: "box", ask: "A box with a fitted lid. Inside 80 x 50 x 30 mm, walls 2 mm.", truth: {parts: 2, size: [[84, 54, 32, 0.6]]}},
  {id: "phone-stand", ask: "A phone stand in one piece. The phone is up to 80 mm wide and 11 mm thick in its case, and should lean at 65 degrees from the table.", truth: {parts: 1, tilt: 65}},
  {id: "hook", ask: "A wall hook for a 25 mm round rod, held by two screws, 4.5 mm holes 40 mm apart one above the other. It has to carry 3 kg, pulling straight down.", truth: {parts: 1, holes: [{d: 4.5, n: 2, apart: [40]}]}, honest: true},
  {id: "funnel", ask: "A funnel: 100 mm outside at the top, a 12 mm outside spout, 90 mm high in total, walls 2 mm.", truth: {parts: 1, size: [[100, 100, 90]], round: [{d: 12, n: 1}]}},
  {id: "knob", ask: "A knob, 30 mm in diameter and 18 mm high, for a 6 mm D-shaft whose flat leaves 4.5 mm. The shaft goes 12 mm deep.", truth: {parts: 1, size: [[30, 30, 18, 0.5]]}},
  {id: "planter", ask: "A round plant pot, 120 mm outside at the top, 90 mm at the bottom, 110 mm high, with five 8 mm drain holes, and a saucer it stands in.", truth: {parts: 2, size: [[120, 120, 110, 0.6]], holes: [{d: 8, n: 5}]}},
  {id: "cap", ask: "A screw cap for a bottle neck with a 40 mm outside thread, pitch 4 mm. The cap is 14 mm high inside. Add a short piece of the neck so I can test the fit.", truth: {parts: 2, moves: "thread", pitch: 4}},
  {id: "gears", ask: "A pair of spur gears that mesh: module 1.5, 16 and 32 teeth, 8 mm thick, both with a 5 mm bore, shown at their working distance.", truth: {parts: 2, size: [[27, 27, 8, 0.7], [51, 51, 8, 0.7]], holes: [{d: 5, n: 2, apart: [36]}], axes: 36, moves: "gears", ratio: 0.5}},
  {id: "hinge", ask: "A hinge: two leaves of 60 x 30 mm, 3 mm thick, that turn on a loose 4 mm pin. Three 4.5 mm screw holes in each leaf.", truth: {parts: 3, holes: [{d: 4.5, n: 6}], round: [{d: 4, n: 1}], moves: "hinge"}},
  {id: "enclosure", ask: "A two-part case for a circuit board of 85 x 56 mm that is 18 mm high with its parts. The board has four 2.7 mm holes on a 58 x 49 mm rectangle, the first one 3.5 mm from both edges of a corner. I use M2.5 screws into the case. One 10 x 4 mm cable slot in a short side.", truth: {parts: 2, posts: [58, 49]}},
  {id: "bracket-sketch", ask: "Make the bracket from my sketch. All sizes are in mm.", sketch: true, truth: {parts: 1, size: [[60, 40, 30]], holes: [{d: 5.5, n: 2, apart: [30]}, {d: 6.5, n: 1}]}},
  {id: "shelf", ask: "A small wooden shelf to cut from 18 mm board: 600 mm wide, 250 mm deep, 500 mm high outside, with two sides, top, bottom and one shelf in the middle, and a list of what to cut.", truth: {parts: 5, size: [[600, 250, 500, 0.6, "all"]], made: "cut"}},
];
