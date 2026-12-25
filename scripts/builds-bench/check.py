"""Measures an exported STEP against what was asked. Arguments: STEP file, truth as JSON, report as JSON."""
import itertools, json, math, sys
from build123d import Axis, GeomType, Pos, import_step

shape, truth, report = import_step(sys.argv[1]), json.loads(sys.argv[2]), json.loads(sys.argv[3])
solids, wrong = list(shape.solids()), []

def box(s):
    size = s.bounding_box().size
    return sorted((size.X, size.Y, size.Z))

# Round faces: (diameter, inside?, axis position, axis direction, solid). A hole
# cut in several pieces, or through several walls, on one axis is one hole.
rounds = []
for number, solid in enumerate(solids):
    for face in solid.faces():
        if face.geom_type != GeomType.CYLINDER:
            continue
        axis = face.axis_of_rotation
        point = face.position_at(0.5, 0.5)
        along = (point - axis.position).dot(axis.direction)
        outward = point - (axis.position + axis.direction * along)
        inside = face.normal_at(point).dot(outward) < 0
        rounds.append((round(2 * face.radius, 2), inside, axis, number))

def same_line(a, b):
    away = b.position - a.position
    return abs(abs(a.direction.dot(b.direction)) - 1) < 1e-4 and (away - a.direction * away.dot(a.direction)).length < 0.05

def distinct(diameter, inside):
    found = []
    for d, hole, axis, number in rounds:
        if abs(d - diameter) < 0.06 and hole == inside and not any(same_line(axis, other) and (inside or number == n) for other, n in found):
            found.append((axis, number))
    return found

def distance(a, b):
    away = b.position - a.position
    return (away - a.direction * away.dot(a.direction)).length

if "parts" in truth and len(solids) != truth["parts"]:
    wrong.append("%d solids, wanted %d" % (len(solids), truth["parts"]))
for wanted in truth.get("size", []):
    tolerance = wanted[3] if len(wanted) > 3 else 0.3
    boxes = [box(shape)] if len(wanted) > 4 else [box(s) for s in solids]
    if not any(all(abs(x - y) <= tolerance for x, y in zip(b, sorted(wanted[:3]))) for b in boxes):
        wrong.append("no solid of %s, found %s" % (wanted[:3], [[round(v, 1) for v in b] for b in boxes]))
for hole in truth.get("holes", []):
    found = distinct(hole["d"], True)
    if len(found) < hole["n"]:
        wrong.append("%d holes of %s mm, wanted %d" % (len(found), hole["d"], hole["n"]))
    for apart in hole.get("apart", []):
        if not any(abs(distance(a, b) - apart) < 0.1 for (a, _), (b, _) in itertools.combinations(found, 2)):
            wrong.append("no %s mm holes %s mm apart" % (hole["d"], apart))
for outer in truth.get("round", []):
    if outer["n"] and len(distinct(outer["d"], False)) < outer["n"]:
        wrong.append("no round of %s mm" % outer["d"])
if "tilt" in truth:
    tilts = [math.degrees(math.acos(min(1, abs(f.normal_at().Z)))) for f in shape.faces() if f.geom_type == GeomType.PLANE and f.area > 300]
    if not any(abs(t - truth["tilt"]) <= 1 for t in tilts):
        wrong.append("no large face at %s degrees, found %s" % (truth["tilt"], sorted({round(t) for t in tilts})))
if "axes" in truth and not any(a[3] != b[3] and abs(distance(a[2], b[2]) - truth["axes"]) < 0.1 for a, b in itertools.combinations(rounds, 2)):
    wrong.append("no axes %s mm apart" % truth["axes"])
if "posts" in truth:
    # Four small vertical holes on a rectangle, whatever their diameter.
    x, y = truth["posts"]
    small = [r for r in rounds if r[1] and r[0] <= 3.5 and abs(abs(r[2].direction.Z) - 1) < 1e-4]
    spots = {(round(r[2].position.X, 1), round(r[2].position.Y, 1)) for r in small}
    near = lambda p: any(abs(p[0] - q[0]) < 0.15 and abs(p[1] - q[1]) < 0.15 for q in spots)
    if not any(near((p[0] + w, p[1])) and near((p[0], p[1] + h)) and near((p[0] + w, p[1] + h)) for p in spots for w, h in ((x, y), (y, x))):
        wrong.append("no four posts on %s x %s" % (x, y))
def overlap(a, b):
    """Shared volume in mm3."""
    shared = a & b
    return sum(s.volume for s in shared.solids()) if shared else 0

if truth.get("moves") == "hinge" and len(solids) == 3:
    # The leaves must fold at least 90 degrees round the pin without touching.
    pin, one, two = sorted(solids, key=lambda s: s.volume)
    axis = next(r[2] for r in rounds if not r[1] and solids[r[3]].volume == pin.volume)
    free = max(next((a - 15 for a in range(15, 181, 15) if overlap(one, two.rotate(axis, way * a)) > 1), 180) for way in (1, -1))
    if free < 90 or overlap(one, two) > 1:
        wrong.append("the hinge folds only %d degrees" % free)
if truth.get("moves") == "thread" and len(solids) == 2:
    # Turning half round lifts the cap half a pitch and stays free; pulling it straight up must not work.
    cap, neck = sorted(solids, key=lambda s: -s.bounding_box().max.Z)
    pitch = truth["pitch"]
    if overlap(Pos(0, 0, pitch / 2) * cap.rotate(Axis.Z, 180), neck) > 1:
        wrong.append("the cap does not unscrew")
    if overlap(Pos(0, 0, pitch / 2) * cap, neck) < 20:
        wrong.append("the threads do not hold each other")
if truth.get("moves") == "gears" and len(solids) == 2:
    small, large = sorted(solids, key=lambda s: s.volume)
    def middle(s):
        b = s.bounding_box()
        c = b.center()
        return Axis((c.X, c.Y, c.Z), (0, 0, 1))
    for turn in (3, 7, 11, 16, 20):
        if overlap(small.rotate(middle(small), turn), large.rotate(middle(large), -turn * truth["ratio"])) > 1:
            wrong.append("the gears jam after %d degrees" % turn)
            break
    if overlap(small.rotate(middle(small), 11), large) < 1:
        wrong.append("the teeth do not reach each other")
if "made" in truth and any(p["made"] != truth["made"] for p in report["parts"]):
    wrong.append("parts are not marked as " + truth["made"])
if not all(s.is_valid for s in solids):
    wrong.append("invalid solid")
print(json.dumps({"solids": len(solids), "wrong": wrong}))
