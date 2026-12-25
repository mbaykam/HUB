/**
 * The Python side of 3D builds. One process loads the exact-geometry kernel
 * (build123d on OpenCascade, in ~/.dsh/hub-3d/venv), then gives up its own
 * rights, and only then runs a model script. The script is untrusted: it gets
 * no imports, files, network or other processes; Windows also limits memory
 * and processes and lets it write only to the folder HUB labelled for it.
 */
export const BUILD_WORKER = String.raw`"""HUB 3D builds worker: reads one JSON job per line, answers one JSON line each."""
import ast, builtins, importlib.abc, importlib.machinery, io, json, math, os, struct, sys, time, types, zipfile
from xml.sax.saxutils import quoteattr

# build123d loads drawing, plotting and machine-learning packages it needs only
# for features builds do not use. Leaving them out cuts the start by two thirds.
SKIPPED = {"sklearn", "svgpathtools", "svgwrite", "ezdxf", "IPython", "lib3mf", "ocpsvg", "sympy", "threejs_materials",
           "bd_materials", "svgelements", "joblib", "requests", "trimesh", "matplotlib", "ocp_gordon"}

class _Any(type):
    def __getattr__(cls, name):
        if name.startswith("__"):
            raise AttributeError(name)
        return _Missing
    def __or__(cls, other): return cls
    def __ror__(cls, other): return cls

class _Missing(metaclass=_Any):
    def __init__(self, *args, **kwargs): pass
    def __class_getitem__(cls, item): return cls

class _MissingModule(types.ModuleType):
    def __getattr__(self, name):
        if name.startswith("__"):
            raise AttributeError(name)
        return _Missing

class _Skip(importlib.abc.MetaPathFinder, importlib.abc.Loader):
    def find_spec(self, name, path=None, target=None):
        if name.split(".")[0] in SKIPPED:
            return importlib.machinery.ModuleSpec(name, self, is_package=True)
    def create_module(self, spec): return _MissingModule(spec.name)
    def exec_module(self, module): pass

sys.meta_path.insert(0, _Skip())
import numpy as np
import build123d as b3d
from PIL import Image, ImageDraw, ImageFont

OUT = os.path.realpath(sys.argv[1])
MEMORY = int(sys.argv[2]) * 1024 * 1024
wire = os.fdopen(os.dup(1), "w", encoding="utf-8", newline="\n")

# ---- Limits --------------------------------------------------------------

def give_up_rights():
    """Job object (memory, one process) and low integrity: no writing outside OUT."""
    if sys.platform != "win32":
        import resource
        resource.setrlimit(resource.RLIMIT_AS, (MEMORY, MEMORY))
        return
    import ctypes
    from ctypes import wintypes
    k, a = ctypes.WinDLL("kernel32", use_last_error=True), ctypes.WinDLL("advapi32", use_last_error=True)

    class Basic(ctypes.Structure):
        _fields_ = [("ProcessTime", ctypes.c_int64), ("JobTime", ctypes.c_int64), ("Flags", wintypes.DWORD), ("MinSet", ctypes.c_size_t),
                    ("MaxSet", ctypes.c_size_t), ("Active", wintypes.DWORD), ("Affinity", ctypes.c_size_t), ("Priority", wintypes.DWORD), ("Scheduling", wintypes.DWORD)]
    class Extended(ctypes.Structure):
        _fields_ = [("Basic", Basic), ("Io", ctypes.c_uint64 * 6), ("ProcessMemory", ctypes.c_size_t), ("JobMemory", ctypes.c_size_t),
                    ("PeakProcess", ctypes.c_size_t), ("PeakJob", ctypes.c_size_t)]
    k.CreateJobObjectW.restype = k.GetCurrentProcess.restype = wintypes.HANDLE
    k.SetInformationJobObject.argtypes = [wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD]
    k.AssignProcessToJobObject.argtypes = [wintypes.HANDLE, wintypes.HANDLE]
    job, limits = k.CreateJobObjectW(None, None), Extended()
    # One process, a memory ceiling, no crash dialogs, and end with the job.
    limits.Basic.Flags = 0x8 | 0x100 | 0x400 | 0x2000
    limits.Basic.Active = 1
    limits.ProcessMemory = MEMORY
    if not k.SetInformationJobObject(job, 9, ctypes.byref(limits), ctypes.sizeof(limits)) or not k.AssignProcessToJobObject(job, k.GetCurrentProcess()):
        raise OSError("could not limit the model process")

    class Label(ctypes.Structure):
        _fields_ = [("Sid", ctypes.c_void_p), ("Attributes", wintypes.DWORD)]
    a.OpenProcessToken.argtypes = [wintypes.HANDLE, wintypes.DWORD, ctypes.POINTER(wintypes.HANDLE)]
    a.ConvertStringSidToSidW.argtypes = [wintypes.LPCWSTR, ctypes.POINTER(ctypes.c_void_p)]
    a.SetTokenInformation.argtypes = [wintypes.HANDLE, ctypes.c_int, ctypes.c_void_p, wintypes.DWORD]
    a.CreateRestrictedToken.argtypes = [wintypes.HANDLE, wintypes.DWORD, wintypes.DWORD, ctypes.c_void_p, wintypes.DWORD, ctypes.c_void_p, wintypes.DWORD, ctypes.c_void_p, ctypes.POINTER(wintypes.HANDLE)]
    a.DuplicateTokenEx.argtypes = [wintypes.HANDLE, wintypes.DWORD, ctypes.c_void_p, ctypes.c_int, ctypes.c_int, ctypes.POINTER(wintypes.HANDLE)]
    a.SetThreadToken.argtypes = [ctypes.c_void_p, wintypes.HANDLE]
    def sid_of(text):
        sid = ctypes.c_void_p()
        if not a.ConvertStringSidToSidW(text, ctypes.byref(sid)):
            raise OSError("could not prepare the model process rights")
        return sid
    token, narrow, worn = wintypes.HANDLE(), wintypes.HANDLE(), wintypes.HANDLE()
    if not a.OpenProcessToken(k.GetCurrentProcess(), 0x0001 | 0x0002 | 0x0008 | 0x0020 | 0x0080, ctypes.byref(token)):
        raise OSError("could not open the model process token")
    label = Label(sid_of("S-1-16-4096"), 0x20)
    if not a.SetTokenInformation(token, 25, ctypes.byref(label), ctypes.sizeof(label)):
        raise OSError("could not lower the model process rights")
    # The thread that runs the script may open only what is granted to
    # RESTRICTED, which is the work folder. The rest of the disk is closed to
    # it, also for native code, and so the network libraries cannot load.
    allowed = (Label * 1)(Label(sid_of("S-1-5-12"), 0))
    if not a.CreateRestrictedToken(token, 0x1, 0, None, 0, None, 1, ctypes.byref(allowed), ctypes.byref(narrow)) \
       or not a.DuplicateTokenEx(narrow, 0x0004 | 0x0008, None, 2, 2, ctypes.byref(worn)) or not a.SetThreadToken(None, worn):
        raise OSError("could not close the user's folders to the model process (%d)" % ctypes.get_last_error())
READABLE = tuple(os.path.normcase(os.path.realpath(p)) + os.sep for p in
                 {sys.prefix, sys.base_prefix, OUT, os.path.join(os.environ.get("SystemRoot", "/usr/share"), "Fonts")})
REFUSED = ("socket.", "subprocess.", "ctypes.", "winreg.", "shutil.", "ftplib.", "urllib.", "http.", "smtplib.", "webbrowser.", "pty.", "mmap.",
           "os.system", "os.exec", "os.spawn", "os.posix_spawn", "os.startfile", "os.fork", "os.remove", "os.rename", "os.rmdir", "os.mkdir", "os.link",
           "os.symlink", "os.chmod", "os.chown", "os.truncate", "os.utime", "os.kill", "os.putenv", "os.add_dll",
           "_winapi.", "msvcrt.", "sys.addaudithook", "sys.settrace", "sys.setprofile", "code.__new__")
locked = ran = False

def guard(event, args):
    if not locked:
        return
    if event == "open":
        path, mode, flags = (tuple(args) + (None, None, None))[:3]
        if isinstance(path, int):
            return
        full = os.path.normcase(os.path.realpath(os.fsdecode(path)))
        writing = (isinstance(mode, str) and any(c in mode for c in "wax+")) or (isinstance(flags, int) and flags & (os.O_WRONLY | os.O_RDWR | os.O_CREAT))
        inside = full.startswith(os.path.normcase(OUT) + os.sep)
        if inside or (not writing and full.startswith(READABLE)):
            return
        raise PermissionError("A model cannot open files.")
    if event in ("os.listdir", "os.scandir"):
        if os.path.normcase(os.path.realpath(os.fsdecode(args[0] or "."))).startswith(tuple(p.rstrip(os.sep) for p in READABLE)):
            return
        raise PermissionError("A model cannot list folders.")
    if event.startswith(REFUSED):
        raise PermissionError("A model cannot do that (" + event.split(".")[0] + ").")

# ---- What a model script may use ------------------------------------------

class ModelError(Exception):
    pass

HIDDEN = {"gi_frame", "gi_code", "cr_frame", "cr_code", "ag_frame", "ag_code", "tb_frame", "tb_next", "f_back", "f_globals", "f_builtins", "f_locals", "f_code",
          "func_globals", "co_code", "mro", "wrapped", "format_map", "make_text"}
def exports(name):
    return name.startswith(("export_", "import_", "Export")) or name in ("Mesher", "TechnicalDrawing")

def screened(code):
    """Parses a script and refuses anything that is not plain modeling code."""
    try:
        tree = ast.parse(code)
    except SyntaxError as error:
        raise ModelError("Line %s: %s" % (error.lineno, error.msg))
    def no(node, text):
        raise ModelError("Line %s: %s" % (getattr(node, "lineno", "?"), text))
    kept = []
    for node in tree.body:
        if isinstance(node, (ast.Import, ast.ImportFrom)):
            names = [node.module] if isinstance(node, ast.ImportFrom) else [n.name for n in node.names]
            if any(n not in ("build123d", "math") for n in names) or any(n.asname for n in node.names):
                no(node, "only build123d and math are available, and they are already loaded; remove the import")
            if isinstance(node, ast.ImportFrom) and node.module == "math":
                kept += ast.parse("\n".join("%s = math.%s" % (n.name, n.name) for n in node.names if n.name != "*")).body
            continue
        kept.append(node)
    tree.body = kept
    for node in ast.walk(tree):
        if isinstance(node, (ast.Import, ast.ImportFrom)):
            no(node, "put no imports inside functions")
        if isinstance(node, (ast.ClassDef, ast.AsyncFunctionDef, ast.Await, ast.AsyncFor, ast.AsyncWith, ast.Match)):
            no(node, "classes, match and async code are not available; use functions")
        if isinstance(node, ast.Attribute) and (node.attr.startswith("_") or node.attr in HIDDEN or exports(node.attr)):
            no(node, "'%s' is not available in a model" % node.attr)
        if isinstance(node, ast.Name) and (node.id.startswith("__") or exports(node.id)):
            no(node, "'%s' is not available in a model" % node.id)
    return ast.fix_missing_locations(tree)

SAFE = ["abs", "all", "any", "bool", "dict", "divmod", "enumerate", "filter", "float", "frozenset", "int", "isinstance", "len", "list", "map", "max", "min",
        "pow", "print", "range", "repr", "reversed", "round", "set", "slice", "sorted", "str", "sum", "tuple", "zip", "True", "False", "None", "Exception",
        "ValueError", "TypeError", "ArithmeticError", "ZeroDivisionError", "RuntimeError", "IndexError", "KeyError", "AssertionError", "StopIteration"]

COLORS = ["#8FB3FF", "#FFB777", "#86D9A8", "#E79AD0", "#F1D36B", "#7FD3DA", "#C3A8FF", "#F08F8F"]

def number(value, what):
    if isinstance(value, bool) or not isinstance(value, (int, float)) or not math.isfinite(value):
        raise ModelError(what + " must be a number")
    return value

def words(value, limit):
    return " ".join(str(value).split())[:limit]

def solid_of(shape, name):
    if isinstance(shape, (b3d.BuildPart,)):
        shape = shape.part
    if isinstance(shape, (list, tuple, b3d.ShapeList)):
        shape = b3d.Compound(children=[s for s in shape])
    if not isinstance(shape, b3d.Shape):
        raise ModelError("part '%s': give a solid, not %s" % (name, type(shape).__name__))
    if not shape.solids():
        raise ModelError("part '%s' has no solid in it (it is empty, or only a face or a line)" % name)
    return shape

class Model:
    """What one script says about itself."""
    def __init__(self, values):
        self.values, self.sizes, self.parts, self.measures, self.steps, self.buys, self.guesses = values, [], [], [], [], [], []

    def size(self, name, value, low, high, note="", step=None):
        name = words(name, 40)
        value, low, high = number(value, name), number(low, name), number(high, name)
        if not low <= value <= high:
            raise ModelError("size '%s': %s is outside %s to %s" % (name, value, low, high))
        if any(s["name"] == name for s in self.sizes):
            raise ModelError("size '%s' is used twice" % name)
        if len(self.sizes) >= 24:
            raise ModelError("at most 24 sizes")
        whole = all(isinstance(v, int) for v in (value, low, high)) and (step is None or isinstance(step, int))
        now = self.values.get(name, value)
        now = min(high, max(low, number(now, name)))
        now = int(round(now)) if whole and (step or 1) >= 1 and self.values.get(name, value) == int(self.values.get(name, value)) else now
        step = number(step, name) if step else (1 if high - low >= 20 else 0.5 if high - low >= 5 else 0.1)
        self.sizes.append({"name": name, "value": now, "default": value, "min": low, "max": high, "step": step, "note": words(note, 120)})
        return now

    def part(self, name, shape, color=None, made="print", explode=(0, 0, 0), print_turn=(0, 0, 0), material=""):
        name = words(name, 40)
        if any(p["name"] == name for p in self.parts):
            raise ModelError("two parts are called '%s'" % name)
        if len(self.parts) >= 60:
            raise ModelError("at most 60 parts")
        if made not in ("print", "cut", "buy"):
            raise ModelError("part '%s': made is print, cut or buy" % name)
        if color is not None and not (isinstance(color, str) and len(color) == 7 and color[0] == "#" and all(c in "0123456789abcdefABCDEF" for c in color[1:])):
            raise ModelError("part '%s': color is like #8FB3FF" % name)
        for vector, what in ((explode, "explode"), (print_turn, "print_turn")):
            if len(tuple(vector)) != 3:
                raise ModelError("part '%s': %s needs three numbers" % (name, what))
        self.parts.append({"name": name, "shape": solid_of(shape, name), "color": color or COLORS[len(self.parts) % len(COLORS)], "made": made,
                           "explode": [float(number(v, "explode")) for v in explode], "turn": [float(number(v, "print_turn")) for v in print_turn], "material": words(material, 60)})
        return shape

    def measure(self, label, value, wanted, tolerance=0.1):
        value, wanted = float(number(value, "measure")), float(number(wanted, "measure"))
        self.measures.append({"label": words(label, 80), "value": round(value, 3), "wanted": round(wanted, 3), "ok": abs(value - wanted) <= abs(number(tolerance, "tolerance")) + 1e-9})

    def step(self, text): self.steps.append(words(text, 400))
    def buy(self, name, count=1, note=""): self.buys.append({"name": words(name, 80), "count": int(count), "note": words(note, 120)})
    def guess(self, text): self.guesses.append(words(text, 200))

def screw(diameter, pitch, length, clearance=0):
    """A right-hand threaded rod with 45 degree flanks (prints without support) along +Z from z=0.
    For the hole, subtract screw(..., clearance=0.3)."""
    r, depth = diameter / 2 + clearance, pitch * 0.38
    root = r - depth
    if root <= 0.5 or length <= 0 or pitch < 0.8:
        raise ModelError("screw: the thread is too coarse or too fine (pitch at least 0.8), or a size is not positive")
    bottom = (b3d.Align.CENTER, b3d.Align.CENTER, b3d.Align.MIN)
    # The kernel can drop a whole piece of a thread without an error, so the
    # volume is compared with the calculated one and the cut is moved a little.
    middle = root + depth * (0.46 + 0.16) / (3 * 0.54)
    wanted = math.pi * root ** 2 * length + 2 * math.pi * middle * 0.54 * depth * length
    for inset, lead in ((0.03, 1), (0.02, 1.13), (0.035, 1.31), (0.025, 1.47), (0.015, 1.21)):
        inside = pitch * inset
        try:
            path = b3d.Helix(pitch, length + 2 * lead * pitch, root)
            with b3d.BuildSketch(b3d.Plane(origin=(root, 0, 0), x_dir=(1, 0, 0), z_dir=(0, -1, 0))) as profile:
                b3d.Polygon((-inside, -pitch * 0.46 - inside), (depth, -pitch * 0.08), (depth, pitch * 0.08), (-inside, pitch * 0.46 + inside), align=None)
            ridge = b3d.sweep(profile.sketch.faces()[0], path=path, is_frenet=True)
            rod = b3d.Pos(0, 0, -lead * pitch) * (b3d.Cylinder(root, length + 2 * lead * pitch, align=bottom) + ridge)
            result = rod & b3d.Cylinder(r + 1, length, align=bottom)
            solids = result.solids()
            if len(solids) == 1 and result.is_valid and abs(solids[0].volume / wanted - 1) < 0.015:
                return solids[0]
        except (RuntimeError, ValueError, AttributeError):
            pass
    raise ModelError("screw: this thread could not be built; change the diameter or pitch a little")

def gear(teeth, module, thickness, bore=0, backlash=0.1, pressure=20):
    """An involute spur gear on z=0, one tooth on +X. Mesh two at module*(z1+z2)/2 apart."""
    teeth = int(teeth)
    if teeth < 8 or module <= 0 or thickness <= 0:
        raise ModelError("gear: use at least 8 teeth and positive sizes")
    alpha = math.radians(pressure)
    pitch_r, base = module * teeth / 2, module * teeth / 2 * math.cos(alpha)
    outer, root = pitch_r + module, pitch_r - 1.25 * module
    if bore and bore / 2 > root - 0.8:
        raise ModelError("gear: the bore leaves no wall under the teeth")
    inv = lambda a: math.tan(a) - a
    half = math.pi / (2 * teeth) - backlash / (2 * pitch_r)
    at = lambda r: half + inv(alpha) - inv(math.acos(min(1, base / r)))
    start = max(base, root)
    flank = [(r, at(r)) for r in [start + (outer - start) * (i / 8) ** 1.5 for i in range(9)]]
    if flank[-1][1] <= 0:
        raise ModelError("gear: the teeth come to a point; use fewer teeth or less pressure angle")
    points = []
    for t in range(teeth):
        c = 2 * math.pi * t / teeth
        one = [(root, -flank[0][1])] if root < start - 1e-6 else []
        one += [(r, -w) for r, w in flank] + [(outer, 0)] + [(r, w) for r, w in reversed(flank)]
        one += [(root, flank[0][1])] if root < start - 1e-6 else []
        one += [(root, math.pi / teeth)]
        points += [(r * math.cos(c + w), r * math.sin(c + w)) for r, w in one]
    face = b3d.make_face(b3d.Polyline(*points, close=True))
    body = b3d.extrude(face, thickness)
    if bore:
        body = body - b3d.Cylinder(bore / 2, thickness * 3)
    return body

FONTS = {}
def keep_fonts():
    """Copies a few system fonts into the work folder: later the system's own are out of reach."""
    folder = os.path.join(os.environ.get("SystemRoot", ""), "Fonts")
    for name, regular, bold in (("arial", "arial.ttf", "arialbd.ttf"), ("arial black", "ariblk.ttf", "ariblk.ttf"), ("courier new", "cour.ttf", "courbd.ttf"),
                                ("georgia", "georgia.ttf", "georgiab.ttf"), ("impact", "impact.ttf", "impact.ttf"), ("times new roman", "times.ttf", "timesbd.ttf"), ("verdana", "verdana.ttf", "verdanab.ttf")):
        kept = {}
        for heavy, file in ((False, regular), (True, bold)):
            if os.path.isfile(os.path.join(folder, file)):
                kept[heavy] = os.path.join(OUT, file)
                with open(os.path.join(folder, file), "rb") as source, open(kept[heavy], "wb") as copy:
                    copy.write(source.read())
        if len(kept) == 2:
            FONTS[name] = kept

def letters(txt, font_size, font="Arial", font_style=b3d.FontStyle.REGULAR, align=(b3d.Align.CENTER, b3d.Align.CENTER), rotation=0, mode=b3d.Mode.ADD):
    """Text without a way to name a font file: a path there could reach other folders or the network."""
    bold = font_style in (b3d.FontStyle.BOLD, b3d.FontStyle.BOLDITALIC)
    file = FONTS.get(str(font).lower(), FONTS.get("arial", {})).get(bold)
    return b3d.Text(str(txt), font_size=font_size, font="Arial", font_path=file, font_style=font_style, align=align, rotation=rotation, mode=mode)

def namespace(model):
    space = {name: getattr(b3d, name) for name in b3d.__all__ if not exports(name) and not isinstance(getattr(b3d, name), types.ModuleType)}
    facts = types.SimpleNamespace(**{n: getattr(math, n) for n in dir(math) if not n.startswith("_")})
    space.update({"math": facts, "size": model.size, "part": model.part, "measure": model.measure, "step": model.step, "buy": model.buy, "guess": model.guess,
                  "screw": screw, "gear": gear, "Text": letters, "__name__": "model", "__builtins__": {n: getattr(builtins, n) for n in SAFE}})
    return space

# ---- Meshes and checks ------------------------------------------------------

def mesh_of(shape, tolerance, angle=0.2):
    vertices, triangles = shape.tessellate(tolerance, angle)
    v = np.array([(p.X, p.Y, p.Z) for p in vertices], dtype=np.float64).reshape(-1, 3)
    t = np.array(triangles, dtype=np.int64).reshape(-1, 3)
    if len(t):
        a, b, c = v[t[:, 0]], v[t[:, 1]], v[t[:, 2]]
        t = t[np.linalg.norm(np.cross(b - a, c - a), axis=1) > 1e-12]
    return v, t

def welded(v, t):
    """Shared corners, as slicers and closedness checks need them."""
    keys, back = np.unique(np.round(v, 5), axis=0, return_inverse=True)
    t = back.reshape(-1)[t]
    return keys, t[(t[:, 0] != t[:, 1]) & (t[:, 1] != t[:, 2]) & (t[:, 0] != t[:, 2])]

def closed(t):
    edges = np.sort(np.concatenate([t[:, [0, 1]], t[:, [1, 2]], t[:, [2, 0]]]), axis=1)
    return bool(len(edges)) and bool((np.unique(edges, axis=0, return_counts=True)[1] % 2 == 0).all())

def facets(v, t):
    a, b, c = v[t[:, 0]], v[t[:, 1]], v[t[:, 2]]
    n = np.cross(b - a, c - a)
    length = np.linalg.norm(n, axis=1)
    return n / np.maximum(length, 1e-15)[:, None], length / 2

THIN = 0.8
def thinnest(v, t, samples=900):
    """Wall thickness by looking straight through the part from points on its surface."""
    normal, area = facets(v, t)
    if len(t) > 14000 or not area.sum():
        return None
    rng = np.random.default_rng(7)
    pick = rng.choice(len(t), samples, p=area / area.sum())
    r1, r2 = np.sqrt(rng.random(samples)), rng.random(samples)
    a, b, c = v[t[:, 0]], v[t[:, 1]], v[t[:, 2]]
    origin = (1 - r1)[:, None] * a[pick] + (r1 * (1 - r2))[:, None] * b[pick] + (r1 * r2)[:, None] * c[pick]
    direction = -normal[pick]
    e1, e2, walls = b - a, c - a, []
    for i in range(samples):
        p = np.cross(direction[i], e2)
        det = np.einsum("ij,ij->i", e1, p)
        safe = np.where(np.abs(det) < 1e-12, 1e30, det)
        s = origin[i] - a
        u = np.einsum("ij,ij->i", s, p) / safe
        q = np.cross(s, e1)
        w = q @ direction[i] / safe
        far = np.einsum("ij,ij->i", e2, q) / safe
        hit = (u >= -1e-9) & (w >= -1e-9) & (u + w <= 1 + 1e-9) & (far > 1e-4)
        if hit.any():
            index = np.flatnonzero(hit)[np.argmin(far[hit])]
            # Two faces across a wall look away from each other; an edge does not count.
            if normal[index] @ normal[pick[i]] < -0.85:
                walls.append((float(far[index]), origin[i]))
    if len(walls) < 20:
        return None
    walls.sort(key=lambda w: w[0])
    thin = [w for w in walls if w[0] < THIN]
    typical = walls[len(walls) // 100]
    return {"min": round(typical[0], 2), "thinShare": round(len(thin) / samples, 3), "at": [round(float(x), 1) for x in typical[1]]}

def turned(shape, turn):
    return b3d.Rotation(*turn) * shape if any(turn) else shape

def overhang(v, t):
    normal, area = facets(v, t)
    low = v[:, 2].min()
    middle = v[t].mean(axis=1)[:, 2]
    down = (normal[:, 2] < -0.72) & (middle > low + 0.15)
    bed = (normal[:, 2] < -0.99) & (middle < low + 0.05)
    return round(float(area[down].sum()) / 100, 2), round(float(area[bed].sum()) / 100, 2)

def check(model, meshes, full):
    problems, warnings = [], []
    for m in model.measures:
        if not m["ok"]:
            problems.append("%s is %s mm, wanted %s mm." % (m["label"], m["value"], m["wanted"]))
    facts = []
    for p, (v, t) in zip(model.parts, meshes):
        shape, name = p["shape"], p["name"]
        box, solids = shape.bounding_box(), shape.solids()
        fact = {"name": name, "color": p["color"], "made": p["made"], "material": p["material"], "explode": p["explode"],
                "size": [round(x, 2) for x in (box.size.X, box.size.Y, box.size.Z)], "low": [round(x, 2) for x in (box.min.X, box.min.Y, box.min.Z)],
                "volume": round(sum(s.volume for s in solids) / 1000, 2), "pieces": len(solids)}
        if not shape.is_valid or any(s.volume <= 0 for s in solids):
            problems.append("%s is not a valid solid." % name)
        elif not closed(welded(v, t)[1]):
            warnings.append("%s: its surface mesh has small gaps; a slicer may need to repair it." % name)
        if len(solids) > 1:
            problems.append("%s is %d separate pieces; join them or make them separate parts." % (name, len(solids)))
        if p["made"] == "print":
            pv, pt = mesh_of(turned(shape, p["turn"]), 0.1, 0.4) if any(p["turn"]) else (v, t)
            over, bed = overhang(pv, pt)
            fact["overhang"], fact["bed"] = over, bed
            if over > 0.5:
                warnings.append("%s: %.1f cm2 hangs over at more than 45 degrees as printed; it may need support." % (name, over))
            if bed < 0.2:
                warnings.append("%s: only %.2f cm2 touches the print bed; it may come loose." % (name, bed))
            if full:
                wall = thinnest(v, t) if len(t) <= 14000 else thinnest(*mesh_of(shape, 0.3, 0.7))
                fact["wall"] = wall["min"] if wall else None
                if wall is None:
                    warnings.append("%s: wall thickness could not be measured." % name)
                elif wall["min"] < THIN and wall["thinShare"] > 0.01:
                    warnings.append("%s: walls down to %.2f mm near %s; under %.1f mm often fails to print." % (name, wall["min"], tuple(wall["at"]), THIN))
        facts.append(fact)
    unknown, pairs = 0, 0
    deadline = time.perf_counter() + (20 if full else 6)
    boxes = [p["shape"].bounding_box() for p in model.parts]
    for i in range(len(boxes)):
        for j in range(i + 1, len(boxes)):
            a, b = boxes[i], boxes[j]
            if any(getattr(a.min, k) > getattr(b.max, k) - 0.01 or getattr(b.min, k) > getattr(a.max, k) - 0.01 for k in "XYZ"):
                continue
            if time.perf_counter() > deadline:
                unknown += 1
                continue
            pairs += 1
            try:
                common = model.parts[i]["shape"] & model.parts[j]["shape"]
                shared = sum(s.volume for s in common.solids()) if common is not None and hasattr(common, "solids") else sum(s.volume for c in (common or []) for s in c.solids())
            except Exception:
                unknown += 1
                continue
            if shared > 0.5:
                problems.append("%s and %s run into each other (%.1f mm3 shared)." % (model.parts[i]["name"], model.parts[j]["name"], shared))
    if unknown:
        warnings.append("%d pairs of parts could not be checked for collisions." % unknown)
    return facts, problems, warnings, pairs - unknown if pairs else 0

# ---- Files --------------------------------------------------------------------

def edge_lines(shape):
    lines, edges = [], shape.edges()
    if len(edges) > 3000:
        return np.zeros((0, 3))
    for edge in edges:
        try:
            count = 1 if edge.geom_type == b3d.GeomType.LINE else 6 if edge.length < 3 else 24
            points = [edge.position_at(i / count) for i in range(count + 1)]
        except Exception:
            continue
        for p, q in zip(points, points[1:]):
            lines += [(p.X, p.Y, p.Z), (q.X, q.Y, q.Z)]
    return np.array(lines, dtype=np.float64).reshape(-1, 3)

def corner_normals(v, t):
    normal, area = facets(v, t)
    out = np.zeros_like(v)
    for k in range(3):
        np.add.at(out, t[:, k], normal * area[:, None])
    return out / np.maximum(np.linalg.norm(out, axis=1), 1e-15)[:, None]

def write_glb(path, model, meshes, lines):
    """glTF 2: metres, Y up; one node a part, triangles plus its edges as lines."""
    blob, views, accessors, mesh_list, nodes, materials = bytearray(), [], [], [], [], []
    def add(array, kind, component, target, bounds=False):
        data = array.tobytes()
        views.append({"buffer": 0, "byteOffset": len(blob), "byteLength": len(data), "target": target})
        blob.extend(data + b"\0" * (-len(data) % 4))
        entry = {"bufferView": len(views) - 1, "componentType": component, "count": len(array) if kind == "VEC3" else array.size, "type": kind}
        if bounds:
            entry["min"], entry["max"] = array.min(axis=0).tolist(), array.max(axis=0).tolist()
        accessors.append(entry)
        return len(accessors) - 1
    for i, (p, (v, t), line) in enumerate(zip(model.parts, meshes, lines)):
        rgb = [((int(p["color"][k:k + 2], 16) / 255) ** 2.2) for k in (1, 3, 5)]
        materials.append({"name": p["name"], "pbrMetallicRoughness": {"baseColorFactor": rgb + [1], "metallicFactor": 0, "roughnessFactor": 0.6}})
        primitives = [{"attributes": {"POSITION": add(v.astype("<f4"), "VEC3", 5126, 34962, True), "NORMAL": add(corner_normals(v, t).astype("<f4"), "VEC3", 5126, 34962)},
                       "indices": add(t.astype("<u4").reshape(-1), "SCALAR", 5125, 34963), "material": i}]
        if len(line):
            primitives.append({"attributes": {"POSITION": add(line.astype("<f4"), "VEC3", 5126, 34962, True)}, "mode": 1})
        mesh_list.append({"name": p["name"], "primitives": primitives})
        nodes.append({"name": p["name"], "mesh": i})
    s = 0.001
    nodes.append({"name": "build", "children": list(range(len(model.parts))), "matrix": [s, 0, 0, 0, 0, 0, -s, 0, 0, s, 0, 0, 0, 0, 0, 1]})
    text = json.dumps({"asset": {"version": "2.0", "generator": "HUB"}, "scene": 0, "scenes": [{"nodes": [len(nodes) - 1]}], "nodes": nodes, "meshes": mesh_list,
                       "materials": materials, "accessors": accessors, "bufferViews": views, "buffers": [{"byteLength": len(blob)}]}).encode()
    text += b" " * (-len(text) % 4)
    with open(path, "wb") as file:
        file.write(struct.pack("<III", 0x46546C67, 2, 28 + len(text) + len(blob)) + struct.pack("<II", len(text), 0x4E4F534A) + text + struct.pack("<II", len(blob), 0x004E4942) + bytes(blob))

def printable(model):
    """Parts to print, turned as they print, standing on z=0."""
    out = []
    for p in model.parts:
        if p["made"] == "print":
            v, t = welded(*mesh_of(turned(p["shape"], p["turn"]), 0.02, 0.2))
            out.append((p["name"], v - [*((v.min(axis=0) + v.max(axis=0)) / 2)[:2], v[:, 2].min()], t))
    return out

def file_name(name):
    return "".join(c if c.isalnum() else "-" for c in name).strip("-")[:40] or "part"

def write_stl(path, v, t):
    record = np.zeros(len(t), dtype=[("n", "<f4", 3), ("p", "<f4", (3, 3)), ("a", "<u2")])
    record["n"], record["p"] = facets(v, t)[0], v[t]
    with open(path, "wb") as file:
        file.write(b"HUB, millimetres".ljust(80, b" ") + struct.pack("<I", len(t)) + record.tobytes())

def write_3mf(path, parts):
    objects, items, x = [], [], 0.0
    for i, (name, v, t) in enumerate(parts, 1):
        width = float(v[:, 0].max() - v[:, 0].min())
        objects.append('<object id="%d" type="model" name=%s><mesh><vertices>%s</vertices><triangles>%s</triangles></mesh></object>' % (i, quoteattr(name),
            "".join('<vertex x="%.5f" y="%.5f" z="%.5f"/>' % tuple(p) for p in v), "".join('<triangle v1="%d" v2="%d" v3="%d"/>' % tuple(f) for f in t)))
        items.append('<item objectid="%d" transform="1 0 0 0 1 0 0 0 1 %.3f 0 0"/>' % (i, x + width / 2))
        x += width + 8
    with zipfile.ZipFile(path, "w", zipfile.ZIP_DEFLATED) as z:
        z.writestr("[Content_Types].xml", '<?xml version="1.0" encoding="UTF-8"?><Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types"><Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/><Default Extension="model" ContentType="application/vnd.ms-package.3dmanufacturing-3dmodel+xml"/></Types>')
        z.writestr("_rels/.rels", '<?xml version="1.0" encoding="UTF-8"?><Relationships xmlns="http://schemas.openxmlformats.org/package/2006/relationships"><Relationship Target="/3D/3dmodel.model" Id="rel0" Type="http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel"/></Relationships>')
        z.writestr("3D/3dmodel.model", '<?xml version="1.0" encoding="UTF-8"?><model unit="millimeter" xml:lang="en-US" xmlns="http://schemas.microsoft.com/3dmanufacturing/core/2015/02"><resources>%s</resources><build>%s</build></model>' % ("".join(objects), "".join(items)))

def write_exports(folder, model, kinds):
    made = []
    parts = printable(model) if {"stl", "3mf"} & set(kinds) else []
    if "stl" in kinds:
        used = set()
        for name, v, t in parts:
            base = file_name(name)
            while base in used:
                base += "-2"
            used.add(base)
            write_stl(os.path.join(folder, base + ".stl"), v, t)
            made.append(base + ".stl")
    if "3mf" in kinds and parts:
        write_3mf(os.path.join(folder, "print.3mf"), parts)
        made.append("print.3mf")
    if "step" in kinds:
        shapes = []
        for p in model.parts:
            shape = p["shape"]
            shape.label = file_name(p["name"])
            shapes.append(shape)
        whole = shapes[0] if len(shapes) == 1 else b3d.Compound(label="build", children=shapes)
        path = os.path.join(folder, "model.step")
        if not b3d.export_step(whole, path) or not os.path.getsize(path):
            raise ModelError("The STEP file could not be written.")
        made.append("model.step")
    return made

# ---- Pictures -------------------------------------------------------------------

def view(parts, direction, up, side, cut=None):
    """One shaded view with a depth buffer; cut hides everything in front of a plane through the middle."""
    d = np.array(direction, float); d /= np.linalg.norm(d)
    right = np.cross(up, d); right /= np.linalg.norm(right)
    top = np.cross(d, right)
    points = np.concatenate([v for v, _, _, _ in parts])
    center = (points.min(axis=0) + points.max(axis=0)) / 2
    flat = (points - center) @ np.stack([right, top], axis=1)
    scale = side * 0.86 / max(float(np.ptp(flat, axis=0).max()), 1e-6)
    middle = (flat.min(axis=0) + flat.max(axis=0)) / 2
    color, depth = np.full((side * side, 3), 250, np.uint8), np.full(side * side, -1e18)
    light = d * 0.55 + top * 0.65 + right * -0.35; light /= np.linalg.norm(light)
    def place(world, rgb, lift=0.0):
        if cut is not None:
            keep = (world - center) @ np.array(cut, float) <= 0
            world, rgb = world[keep], rgb[keep] if rgb.ndim == 2 else rgb
        q = (world - center) @ np.stack([right, top, d], axis=1)
        x = np.rint((q[:, 0] - middle[0]) * scale + side / 2).astype(int)
        y = np.rint(side / 2 - (q[:, 1] - middle[1]) * scale).astype(int)
        inside = (x >= 0) & (x < side) & (y >= 0) & (y < side)
        index, z = (y * side + x)[inside], q[inside, 2] + lift
        rgb = rgb[inside] if rgb.ndim == 2 else np.broadcast_to(rgb, (len(index), 3))
        np.maximum.at(depth, index, z)
        seen = z >= depth[index]
        color[index[seen]] = rgb[seen]
    for v, t, rgb, line in parts:
        normal, _ = facets(v, t)
        facing = normal @ d
        shade = 0.42 + 0.58 * np.clip(np.abs(normal @ light), 0, 1)
        base = np.where((facing < 0)[:, None], np.array([205, 90, 80.]), np.array(rgb, float)) * shade[:, None]
        # Longest side first, so a sliver gets many points along it and few across.
        chosen = np.arange(len(t)) if cut is not None else np.flatnonzero(facing > 0)
        tri, base = v[t[chosen]], base[chosen]
        sides = np.linalg.norm(np.roll(tri, -1, axis=1) - tri, axis=2)
        first = sides.argmax(axis=1)
        at = np.arange(len(tri))
        a, b, c = tri[at, first], tri[at, (first + 1) % 3], tri[at, (first + 2) % 3]
        long = sides.max(axis=1) if len(tri) else np.zeros(0)
        tall = np.linalg.norm(np.cross(b - a, c - a), axis=1) / np.maximum(long, 1e-12) if len(tri) else long
        level = lambda length: 2 ** np.clip(np.ceil(np.log2(np.maximum(length * scale * 1.3, 1))), 0, 10).astype(int)
        across, up_ = level(long), level(tall)
        for n, m in {(int(x), int(y)) for x, y in zip(across, up_)}:
            # The row on the long side itself fills the pointed ends of slivers.
            u, w = np.meshgrid((np.arange(n) + 0.5) / n, np.append((np.arange(m) + 0.5) / m, 0))
            u, w = u.reshape(1, -1, 1), w.reshape(1, -1, 1)
            group = np.flatnonzero((across == n) & (up_ == m))
            size = max(1, 1000000 // (n * (m + 1)))
            for k in range(0, len(group), size):
                g = group[k:k + size]
                points_ = (a[g, None] * (1 - u) + b[g, None] * u) * (1 - w) + c[g, None] * w
                place(points_.reshape(-1, 3), np.repeat(base[g], n * (m + 1), axis=0).astype(np.uint8))
        if len(line):
            p, q = line[0::2], line[1::2]
            count = int(np.clip(np.linalg.norm(q - p, axis=1).max() * scale * 1.3, 2, side * 2))
            u = np.linspace(0, 1, count)[None, :, None]
            if len(p) * count < 6000000:
                place((p[:, None] + (q - p)[:, None] * u).reshape(-1, 3), np.array([38, 42, 56], np.uint8), 1.6 / scale)
    return Image.fromarray(color.reshape(side, side, 3))

def picture(path, model, meshes, lines):
    parts = [(v, t, [int(p["color"][k:k + 2], 16) for k in (1, 3, 5)], line) for p, (v, t), line in zip(model.parts, meshes, lines)]
    z = (0, 0, 1)
    shots = [("Corner view", view(parts, (1, -1.3, 0.8), z, 440)), ("Front (looks along +Y)", view(parts, (0, -1, 0), z, 440)), ("Right side", view(parts, (1, 0, 0), z, 440)),
             ("Top (front edge below)", view(parts, (0, 0, 1), (0, 1, 0), 440)), ("Cut open through the middle", view(parts, (0.35, -1, 0.45), z, 440, (0, -1, 0)))]
    if len(parts) > 1 and any(any(p["explode"]) for p in model.parts):
        apart = [(v + p["explode"], t, rgb, line + p["explode"] if len(line) else line) for p, (v, t, rgb, line) in zip(model.parts, parts)]
        shots.append(("Taken apart", view(apart, (1, -1.3, 0.8), z, 440)))
    else:
        shots.append(("From below", view(parts, (1, -1.3, -0.9), z, 440)))
    sheet = Image.new("RGB", (1320, 926), (250, 250, 250))
    draw = ImageDraw.Draw(sheet)
    font = ImageFont.load_default(18)
    for i, (name, image) in enumerate(shots):
        x, y = i % 3 * 440, i // 3 * 463
        sheet.paste(image, (x, y + 23))
        draw.text((x + 8, y + 4), name, fill=(60, 64, 80), font=font)
    sheet.save(path)
    view(parts, (1, -1.3, 0.8), z, 512).save(os.path.join(os.path.dirname(path), "thumb.png"))

# ---- One job ----------------------------------------------------------------------

def run(job):
    global locked, ran
    ran = False
    folder, started = os.path.join(OUT, job["folder"]), time.perf_counter()
    model = Model({str(k): v for k, v in (job.get("values") or {}).items()})
    said = io.StringIO()
    tree = screened(job["code"])
    program = compile(tree, "model", "exec", dont_inherit=True)
    space = namespace(model)
    out, sys.stdout = sys.stdout, said
    locked = ran = True
    try:
        exec(program, space)
        if not model.parts:
            raise ModelError("The script made no part. Call part(name, shape) for each part.")
        built = time.perf_counter() - started
        spread = max(max(p["shape"].bounding_box().size.X, p["shape"].bounding_box().size.Y, p["shape"].bounding_box().size.Z) for p in model.parts)
        if spread > 20000:
            raise ModelError("The model is larger than 20 metres; sizes are in millimetres.")
        fine = min(0.25, max(0.02, spread / 1500))
        meshes = [mesh_of(p["shape"], fine) for p in model.parts]
        if sum(len(t) for _, t in meshes) > 400000:
            meshes = [mesh_of(p["shape"], fine * 6, 0.7) for p in model.parts]
        if any(not len(t) for _, t in meshes):
            raise ModelError("A part could not be turned into a surface; it is probably empty.")
        facts, problems, warnings, pairs = check(model, meshes, bool(job.get("full")))
        lines = [edge_lines(p["shape"]) for p in model.parts]
        write_glb(os.path.join(folder, "model.glb"), model, meshes, lines)
        if job.get("full"):
            picture(os.path.join(folder, "views.png"), model, meshes, lines)
        files = write_exports(folder, model, job.get("exports") or [])
        low = [min(f["low"][k] for f in facts) for k in range(3)]
        high = [max(f["low"][k] + f["size"][k] for f in facts) for k in range(3)]
        cuts = {}
        for f in facts:
            if f["made"] == "cut":
                key = (tuple(sorted(f["size"], reverse=True)), f["material"])
                cuts.setdefault(key, []).append(f["name"])
        return {"ok": True, "parts": facts, "size": [round(h - l, 2) for l, h in zip(low, high)], "sizes": model.sizes, "measures": model.measures, "problems": problems[:20],
                "warnings": warnings[:20], "pairs": pairs, "steps": model.steps[:60], "buy": model.buys[:40], "guesses": model.guesses[:20],
                "cut": [{"names": names, "count": len(names), "size": list(key[0]), "material": key[1]} for key, names in cuts.items()],
                "files": files, "triangles": int(sum(len(t) for _, t in meshes)), "printed": said.getvalue()[:1500],
                "buildSeconds": round(built, 2), "seconds": round(time.perf_counter() - started, 2)}
    finally:
        locked = False
        sys.stdout = out

def explain(error):
    if isinstance(error, ModelError):
        return str(error)
    if isinstance(error, MemoryError):
        return "The model needed too much memory. Make it simpler."
    line = None
    trace = error.__traceback__
    while trace:
        if trace.tb_frame.f_code.co_filename == "model":
            line = trace.tb_lineno
        trace = trace.tb_next
    return "%s%s: %s" % ("Line %d: " % line if line else "", type(error).__name__, " ".join(str(error).split())[:400])

def answer(value):
    wire.write(json.dumps(value) + "\n")
    wire.flush()

# Everything the libraries load late is loaded here, while files are still open.
WARM = """
b = fillet(Box(30, 20, 10).edges().filter_by(Axis.Z), 2) - Pos(0, 0, 5) * Cylinder(3, 10)
b = chamfer(b.edges().group_by(Axis.Z)[-1], 0.5)
part("a", b + Pos(0, 0, 5) * extrude(Text("Ab", font_size=5), 1), explode=(0, 0, 9), print_turn=(180, 0, 0))
part("b", Pos(40, 0, 0) * screw(12, 2, 4))
with BuildPart() as p:
    with BuildSketch():
        Rectangle(9, 9)
    extrude(amount=3)
part("c", Pos(80, 0, 0) * p.part)
part("d", Pos(120, 0, 0) * gear(12, 1, 3), made="cut")
"""
sys.addaudithook(guard)
try:
    keep_fonts()
    os.mkdir(os.path.join(OUT, "warm"))
    run({"folder": "warm", "code": WARM, "full": True, "exports": ["stl", "3mf", "step"]})
    give_up_rights()
except Exception as error:
    answer({"ready": False, "error": explain(error)[:300]})
    sys.exit(3)
answer({"ready": True})
for text in sys.stdin:
    try:
        answer(run(json.loads(text)))
    except BaseException as error:
        answer({"ok": False, "ran": ran, "error": explain(error)[:600]})
`;