import { spawn } from "node:child_process";
import { mkdir, mkdtemp, rm, stat, writeFile } from "node:fs/promises";
import { homedir, tmpdir } from "node:os";
import { basename, dirname, extname, join, posix, win32 } from "node:path";
import { installBuilds } from "./builds.ts";

/**
 * Technical 3D modeling on the host PC. The assistant builds models itself
 * (Blender driven by Python, build123d for exact CAD parts) and checks them
 * with hub_model_render: real renders from fixed views with a scale grid, and
 * the model laid over a photo from the same camera, so it can see its own
 * work instead of guessing from numbers.
 *
 * Everything lives in ~/.dsh/hub-3d: blender/ (portable Blender) and venv/
 * (Python with build123d, trimesh, numpy, scipy, OpenCV, Pillow).
 */
export const MODEL_RENDER_TOOL = "hub_model_render";
const VIEWS = ["front", "back", "left", "right", "top", "iso"] as const;
const MODEL_TYPES = new Set([".glb", ".gltf", ".stl", ".ply", ".obj", ".fbx", ".blend", ".step", ".stp"]);
const PHOTO_TYPES = new Set([".jpg", ".jpeg", ".png", ".webp"]);
const TIMEOUT_MS = 6 * 60_000;

const root = () => join(homedir(), ".dsh", "hub-3d");
const blender = () => join(root(), "blender", process.platform === "win32" ? "blender.exe" : "blender");
const python = () => join(root(), "venv", process.platform === "win32" ? "Scripts\\python.exe" : "bin/python");
const isAbsolute = (path: string) => win32.isAbsolute(path) || posix.isAbsolute(path);

export const MODELING_GUIDE = `## Technical 3D modeling
Build models yourself, precisely, with the tools on this PC, and check them with your own eyes.
- Tools: Blender at %USERPROFILE%\\.dsh\\hub-3d\\blender\\blender.exe, scripted with Python (\`blender.exe -b --factory-startup --python-exit-code 1 -P script.py\`), for organic and assembled models: curves with a per-point radius for branches, small meshes placed at exact points for buds and leaves, modifiers, exports to GLB, STL, OBJ and PLY. build123d in %USERPROFILE%\\.dsh\\hub-3d\\venv for exact CAD parts and STEP files. trimesh, numpy, scipy and OpenCV (camera calibration, solvePnP, triangulation) in the same venv.
- Work in real units: metres in Blender and glTF, millimetres in build123d. Get scale from something known in the photos (a tape measure, a pot of known size) and write down every measurement with its source.
- Keep the model parametric: one script that rebuilds it from a table of measured points and sizes, so a correction is a number change, not a redraw.
- After every significant change call ${MODEL_RENDER_TOOL} and look at the views with read_image. To compare with a photo, estimate that photo's camera (solvePnP on points you identified, or the stated position) and pass it as overlay; fix the model until its outline sits on the photo. Report which parts are measured and which are estimated.
- A physical object to make, print or fit is a 3D build: use hub_build_save instead. It checks the solid and puts it on the user's phone.
- hub_image_to_3d (TRELLIS.2) gives only a rough visual draft without scale or small details; never use it as the base for a technical model.
- Long scripts: write them to a file in the project folder and run them, so they can be fixed and rerun. Do not search the whole user profile recursively; it times out.`;

export interface ModelRenderRequest {
  model: string;
  views: typeof VIEWS[number][];
  size: number;
  realistic: boolean;
  overlay?: { photo: string; position: number[]; target: number[]; focalMm?: number; opacity: number };
}

const vector = (value: unknown) => Array.isArray(value) && value.length === 3 && value.every(v => typeof v === "number" && Number.isFinite(v) && Math.abs(v) < 10_000);

export function parseModelRender(args: any): ModelRenderRequest {
  const model = typeof args?.model === "string" ? args.model.trim() : "";
  if (!model || !isAbsolute(model) || !MODEL_TYPES.has(extname(model).toLowerCase())) throw new Error("Give the absolute path of a GLB, glTF, STL, PLY, OBJ, FBX, BLEND or STEP model on this PC.");
  const views = args?.views === undefined ? ["front", "right", "top", "iso"] : args.views;
  if (!Array.isArray(views) || views.length > 6 || views.some((v: unknown) => !(VIEWS as readonly unknown[]).includes(v))) throw new Error(`views is a list of ${VIEWS.join(", ")}.`);
  const size = args?.size === undefined ? 900 : Number(args.size);
  if (!Number.isInteger(size) || size < 256 || size > 2048) throw new Error("size is 256 to 2048 pixels.");
  let overlay: ModelRenderRequest["overlay"];
  if (args?.overlay !== undefined) {
    const o = args.overlay, photo = typeof o?.photo === "string" ? o.photo.trim() : "";
    if (!photo || !isAbsolute(photo) || !PHOTO_TYPES.has(extname(photo).toLowerCase())) throw new Error("overlay.photo is the absolute path of a JPEG, PNG or WebP photo.");
    if (!vector(o.position) || !vector(o.target)) throw new Error("overlay.position and overlay.target are [x, y, z] in the model's units (Blender: Z up).");
    if (o.focalMm !== undefined && !(typeof o.focalMm === "number" && o.focalMm >= 8 && o.focalMm <= 300)) throw new Error("overlay.focalMm is the 35 mm equivalent focal length, 8 to 300.");
    const opacity = o.opacity === undefined ? 0.5 : Number(o.opacity);
    if (!(opacity > 0 && opacity <= 1)) throw new Error("overlay.opacity is above 0 and at most 1.");
    overlay = { photo, position: o.position, target: o.target, ...(o.focalMm ? { focalMm: o.focalMm } : {}), opacity };
  }
  if (!views.length && !overlay) throw new Error("Ask for at least one view or an overlay.");
  return { model, views, size, realistic: args?.realistic === true, ...(overlay ? { overlay } : {}) };
}

export interface ModelRenderResult { images: string[]; dimensions: number[]; triangles: number; grid: number; focalMm?: number; seconds: number }

/** Renders go next to the model: <name>-renders/. */
export const rendersFolder = (model: string) => join(dirname(model), `${basename(model, extname(model))}-renders`);

export async function renderModel(request: ModelRenderRequest, signal?: AbortSignal): Promise<ModelRenderResult> {
  const exe = blender(), py = python();
  if (!(await stat(exe).catch(() => undefined))) throw new Error(`Blender is missing at ${exe}.`);
  if (!(await stat(request.model).catch(() => undefined))?.isFile()) throw new Error("That model file does not exist on this PC.");
  const started = Date.now(), work = await mkdtemp(join(tmpdir(), "hub-render-"));
  try {
    let model = request.model, photo: { path: string; focalMm?: number } | undefined;
    const step = [".step", ".stp"].includes(extname(model).toLowerCase());
    if (step || request.overlay) {
      // Python side: STEP to STL with build123d, and the photo upright (EXIF
      // rotation applied) with its 35 mm focal length from EXIF.
      const prep = join(work, "prep.py");
      await writeFile(prep, PREP_SCRIPT);
      const out = JSON.parse(lastLine(await run(py, ["-I", prep, step ? model : "", join(work, "model.stl"), request.overlay?.photo ?? "", join(work, "photo.png")], signal, 3 * 60_000)));
      if (!out.ok) throw new Error(out.error);
      if (step) model = join(work, "model.stl");
      if (request.overlay) photo = { path: join(work, "photo.png"), focalMm: request.overlay.focalMm ?? out.focalMm ?? undefined };
    }
    const folder = rendersFolder(request.model);
    await mkdir(folder, { recursive: true });
    const script = join(work, "render.py"), job = join(work, "job.json");
    await writeFile(script, BLENDER_SCRIPT);
    await writeFile(job, JSON.stringify({ model, folder, views: request.views, size: request.size, realistic: request.realistic,
      overlay: request.overlay && photo ? { photo: photo.path, position: request.overlay.position, target: request.overlay.target, focalMm: photo.focalMm ?? 26, opacity: request.overlay.opacity } : null }));
    const out = JSON.parse(lastLine(await run(exe, ["-b", "--factory-startup", "--python-exit-code", "1", "-P", script, "--", job], signal, TIMEOUT_MS)));
    if (!out.ok) throw new Error(`Blender could not render the model: ${String(out.error).slice(0, 300)}`);
    return { images: out.images, dimensions: out.dimensions, triangles: out.triangles, grid: out.grid, ...(photo?.focalMm ? { focalMm: photo.focalMm } : {}), seconds: Math.round((Date.now() - started) / 1000) };
  } finally { await rm(work, { recursive: true, force: true }); }
}

function lastLine(output: string) {
  const line = output.split(/\r?\n/).reverse().find(l => l.startsWith("{\"ok\""));
  if (!line) throw new Error("The renderer gave no result.");
  return line;
}

function run(command: string, args: string[], signal: AbortSignal | undefined, timeout: number) {
  return new Promise<string>((resolve, reject) => {
    const child = spawn(command, args, { windowsHide: true });
    let out = "", err = "";
    const timer = setTimeout(() => { child.kill(); reject(new Error(`${basename(command)} took longer than ${Math.round(timeout / 60_000)} minutes and was stopped.`)); }, timeout);
    const abort = () => { child.kill(); reject(new Error("Stopped.")); };
    signal?.addEventListener("abort", abort, { once: true });
    child.stdout.on("data", d => { out += d; });
    child.stderr.on("data", d => { err = (err + d).slice(-4000); });
    child.on("error", e => { clearTimeout(timer); reject(e); });
    child.on("close", code => {
      clearTimeout(timer); signal?.removeEventListener("abort", abort);
      // Both scripts report their own failures as {"ok":false} on stdout.
      if (out.includes("{\"ok\"")) resolve(out); else reject(new Error(err.trim().split(/\r?\n/).at(-1) || `exit ${code}`));
    });
  });
}

export const MODEL_RENDER_PARAMETERS = {
  type: "object",
  properties: {
    model: { type: "string", description: "Absolute path of the model: GLB, glTF, STL, PLY, OBJ, FBX, BLEND or STEP." },
    views: { type: "array", items: { enum: VIEWS }, maxItems: 6, description: "Fixed views; front, right and top are orthographic with a scale grid, iso is perspective. Default front, right, top, iso. Use [] for only an overlay." },
    size: { type: "integer", minimum: 256, maximum: 2048, description: "Image size in pixels (default 900)." },
    realistic: { type: "boolean", description: "Lit, textured render (slower). Default is a clean technical shading with outlines." },
    overlay: {
      type: "object", description: "Lay the model over a photo, rendered from that photo's camera.",
      properties: {
        photo: { type: "string", description: "Absolute path of the photo." },
        position: { type: "array", items: { type: "number" }, minItems: 3, maxItems: 3, description: "Camera position [x, y, z] in model units (Blender: Z up)." },
        target: { type: "array", items: { type: "number" }, minItems: 3, maxItems: 3, description: "Point the camera looks at." },
        focalMm: { type: "number", description: "35 mm equivalent focal length; read from the photo's EXIF when left out (iPhone main camera is about 26)." },
        opacity: { type: "number", description: "Model opacity over the photo, default 0.5." },
      },
      required: ["photo", "position", "target"], additionalProperties: false,
    },
  },
  required: ["model"],
  additionalProperties: false,
} as const;

export function describeRender(result: ModelRenderResult) {
  const [x, y, z] = result.dimensions.map(v => Math.round(v * 1000) / 1000);
  return `Rendered ${result.images.length} image(s) in ${result.seconds} s. Model size ${x} × ${y} × ${z} (model units, X × Y × Z), ${result.triangles} triangles, grid cell ${result.grid}${result.focalMm ? `, overlay at ${result.focalMm} mm` : ""}. Look at them with read_image: ${result.images.join(", ")}.`;
}

export function installModelingGuide(ctx: any): () => Promise<void> {
  const off = ctx.systemPrompt?.section?.({ name: "hub:technical-modeling", order: 95, text: MODELING_GUIDE }), builds = installBuilds(ctx);
  return async () => { if (typeof off === "function") off(); await builds(); };
}

const PREP_SCRIPT = String.raw`import json, sys
step, stl, photo, upright = sys.argv[1:5]
try:
    result = {"ok": True, "focalMm": None}
    if step:
        from build123d import import_step, export_stl
        export_stl(import_step(step), stl)
    if photo:
        from PIL import Image, ImageOps
        image = Image.open(photo)
        focal = image.getexif().get_ifd(0x8769).get(0xA405)
        if focal:
            result["focalMm"] = float(focal)
        image = ImageOps.exif_transpose(image).convert("RGB")
        image.thumbnail((1600, 1600))
        image.save(upright)
    print(json.dumps(result))
except Exception as error:
    print(json.dumps({"ok": False, "error": str(error)[:400]}))
`;

const BLENDER_SCRIPT = String.raw`"""HUB model renderer: fixed technical views with a scale grid, and a photo overlay."""
import bpy, json, math, os, sys
from mathutils import Vector

def report(**value):
    print(json.dumps(value))
    sys.stdout.flush()

try:
    job = json.load(open(sys.argv[sys.argv.index("--") + 1]))
    path = job["model"]
    kind = os.path.splitext(path)[1].lower()
    if kind == ".blend":
        bpy.ops.wm.open_mainfile(filepath=path)
    else:
        for obj in list(bpy.data.objects):
            bpy.data.objects.remove(obj, do_unlink=True)
        importers = {".glb": lambda: bpy.ops.import_scene.gltf(filepath=path), ".gltf": lambda: bpy.ops.import_scene.gltf(filepath=path),
                     ".stl": lambda: bpy.ops.wm.stl_import(filepath=path), ".ply": lambda: bpy.ops.wm.ply_import(filepath=path),
                     ".obj": lambda: bpy.ops.wm.obj_import(filepath=path), ".fbx": lambda: bpy.ops.import_scene.fbx(filepath=path)}
        importers[kind]()
    scene = bpy.context.scene
    meshes = [o for o in scene.objects if o.type == "MESH" and o.visible_get()]
    if not meshes:
        raise RuntimeError("no visible mesh in the model")
    depsgraph = bpy.context.evaluated_depsgraph_get()
    corners = [o.matrix_world @ Vector(c) for o in meshes for c in o.bound_box]
    low = Vector((min(c.x for c in corners), min(c.y for c in corners), min(c.z for c in corners)))
    high = Vector((max(c.x for c in corners), max(c.y for c in corners), max(c.z for c in corners)))
    size = high - low
    center = (low + high) / 2
    span = max(size.x, size.y, size.z) or 1.0
    triangles = sum(len(o.evaluated_get(depsgraph).data.loop_triangles) for o in meshes)

    def material(name, rgba):
        mat = bpy.data.materials.new(name)
        mat.diffuse_color = rgba  # Workbench
        mat.use_nodes = True      # Cycles reads the node tree
        principled = mat.node_tree.nodes.get("Principled BSDF")
        if principled:
            principled.inputs["Base Color"].default_value = rgba
        return mat

    # Scale grid on the ground: about 10 to 20 cells across the model.
    step = 10 ** math.floor(math.log10(span / 10))
    if span / step > 20:
        step *= 5 if span / step > 50 else 2
    import bmesh
    grid_material = material("hub-grid", (0.3, 0.33, 0.4, 1))
    half = math.ceil(span * 0.75 / step) * step
    width = step * 0.025
    count = int(round(2 * half / step))

    def make_grid(name, origin, u, v):
        """Lines every step on the plane through origin spanned by unit vectors u and v."""
        mesh = bpy.data.meshes.new(name)
        bm = bmesh.new()
        for i in range(count + 1):
            offset = -half + i * step
            for (a0, b0, a1, b1) in ((offset - width, -half, offset + width, half), (-half, offset - width, half, offset + width)):
                bm.faces.new([bm.verts.new(origin + u * a + v * b) for a, b in ((a0, b0), (a1, b0), (a1, b1), (a0, b1))])
        bm.to_mesh(mesh)
        bm.free()
        obj = bpy.data.objects.new(name, mesh)
        obj.data.materials.append(grid_material)
        scene.collection.objects.link(obj)
        return obj

    X, Y, Z = Vector((1, 0, 0)), Vector((0, 1, 0)), Vector((0, 0, 1))
    behind = span * 0.6
    ground = Vector((center.x, center.y, low.z - span * 0.002))
    # Orthographic side views look along the ground, so each gets a grid behind the model.
    grids = {"ground": make_grid("hub-grid-ground", ground, X, Y),
             "front": make_grid("hub-grid-front", Vector((center.x, high.y + behind * 0.2, center.z)), X, Z),
             "back": make_grid("hub-grid-back", Vector((center.x, low.y - behind * 0.2, center.z)), X, Z),
             "right": make_grid("hub-grid-right", Vector((low.x - behind * 0.2, center.y, center.z)), Y, Z),
             "left": make_grid("hub-grid-left", Vector((high.x + behind * 0.2, center.y, center.z)), Y, Z)}

    def show_grid(view):
        for name, obj in grids.items():
            obj.hide_render = not (name == view or (name == "ground" and view in ("top", "iso")))

    render = scene.render
    render.film_transparent = False
    if job["realistic"]:
        render.engine = "CYCLES"
        scene.cycles.samples = 48
        scene.cycles.device = "CPU"
        sun = bpy.data.objects.new("hub-sun", bpy.data.lights.new("hub-sun", "SUN"))
        sun.data.energy = 3.0
        sun.rotation_euler = (math.radians(50), 0, math.radians(30))
        scene.collection.objects.link(sun)
        if scene.world is None:
            scene.world = bpy.data.worlds.new("hub-world")
        scene.world.use_nodes = True
        background = scene.world.node_tree.nodes.get("Background")
        if background:
            background.inputs[0].default_value = (0.9, 0.9, 0.92, 1)
            background.inputs[1].default_value = 1.0
    else:
        render.engine = "BLENDER_WORKBENCH"
        shading = scene.display.shading
        shading.light = "STUDIO"
        shading.color_type = "TEXTURE"
        shading.show_cavity = True
        shading.show_object_outline = True
        shading.object_outline_color = (0.1, 0.12, 0.18)
        shading.background_type = "VIEWPORT"
        shading.background_color = (0.97, 0.97, 0.98)
    scene.view_settings.view_transform = "Standard"

    camera = bpy.data.objects.new("hub-camera", bpy.data.cameras.new("hub-camera"))
    scene.collection.objects.link(camera)
    scene.camera = camera
    camera.data.clip_start = span * 0.001
    camera.data.clip_end = span * 100

    def aim(position, target):
        camera.location = Vector(position)
        camera.rotation_mode = "QUATERNION"
        camera.rotation_quaternion = (Vector(target) - Vector(position)).to_track_quat("-Z", "Y")

    images = []
    folder = job["folder"]
    render.resolution_x = render.resolution_y = job["size"]
    render.resolution_percentage = 100
    directions = {"front": (0, -1, 0), "back": (0, 1, 0), "left": (-1, 0, 0), "right": (1, 0, 0), "top": (0, 0, 1), "iso": (1, -1, 0.8)}
    for name in job["views"]:
        d = Vector(directions[name]).normalized()
        if name == "iso":
            camera.data.type = "PERSP"
            camera.data.lens = 50
            camera.data.sensor_width = 36
            aim(center + d * span * 2.4, center)
        else:
            camera.data.type = "ORTHO"
            camera.data.ortho_scale = span * 1.3
            aim(center + d * span * 3, center)
            if name == "top":
                camera.rotation_quaternion = (center - camera.location).to_track_quat("-Z", "Y")
        show_grid(name)
        render.filepath = os.path.join(folder, "view-" + name + ".png")
        bpy.ops.render.render(write_still=True)
        images.append(render.filepath)

    overlay = job.get("overlay")
    if overlay:
        photo = bpy.data.images.load(overlay["photo"])
        w, h = photo.size
        render.resolution_x, render.resolution_y = w, h
        camera.data.type = "PERSP"
        # A 35 mm equivalent focal length refers to the frame's long side (36 mm).
        if w >= h:
            camera.data.sensor_fit, camera.data.sensor_width = "HORIZONTAL", 36
        else:
            camera.data.sensor_fit, camera.data.sensor_height = "VERTICAL", 36
        camera.data.lens = overlay["focalMm"]
        aim(overlay["position"], overlay["target"])
        for obj in grids.values():
            obj.hide_render = True
        render.film_transparent = True
        model_path = os.path.join(folder, "overlay-model.png")
        render.filepath = model_path
        bpy.ops.render.render(write_still=True)
        import numpy as np
        shot = bpy.data.images.load(model_path)
        base = np.array(photo.pixels[:], dtype=np.float32).reshape(h, w, 4)
        top = np.array(shot.pixels[:], dtype=np.float32).reshape(h, w, 4)
        alpha = top[:, :, 3:4] * overlay["opacity"]
        mixed = base.copy()
        mixed[:, :, :3] = base[:, :, :3] * (1 - alpha) + top[:, :, :3] * alpha
        # A bright outline where the model's silhouette ends.
        edge = np.zeros((h, w), dtype=bool)
        solid = top[:, :, 3] > 0.5
        edge[1:, :] |= solid[1:, :] != solid[:-1, :]
        edge[:, 1:] |= solid[:, 1:] != solid[:, :-1]
        mixed[edge, :3] = (1.0, 0.2, 0.6)
        mixed[:, :, 3] = 1
        result = bpy.data.images.new("hub-overlay", w, h)
        result.pixels[:] = mixed.ravel()
        result.filepath_raw = os.path.join(folder, "overlay.png")
        result.file_format = "PNG"
        result.save()
        os.remove(model_path)
        images.append(result.filepath_raw)

    report(ok=True, images=images, dimensions=[size.x, size.y, size.z], triangles=triangles, grid=step)
except Exception as error:
    report(ok=False, error=str(error)[:400])
`;
