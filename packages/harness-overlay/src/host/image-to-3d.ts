import { spawn } from "node:child_process";
import { mkdir, readFile, rm, stat, writeFile } from "node:fs/promises";
import { homedir } from "node:os";
import { basename, dirname, extname, join, posix, win32 } from "node:path";

const isAbsolute = (path: string) => win32.isAbsolute(path) || posix.isAbsolute(path);

/**
 * Photo to 3D model through Microsoft's public TRELLIS.2 Space on Hugging
 * Face (free ZeroGPU). Anonymous callers rarely get a GPU, so the user adds a
 * free Hugging Face read token in Settings; it stays in ~/.dsh/hub-3d and is
 * passed to Python through the environment, never on the command line.
 *
 * The Python side uses gradio_client in the existing hub-3d venv and renders
 * four preview pictures, so the assistant can look at the model it got.
 */
export const IMAGE_TO_3D_TOOL = "hub_image_to_3d";
const RESOLUTIONS = ["512", "1024", "1536"] as const;
const IMAGE_TYPES = new Set([".jpg", ".jpeg", ".png", ".webp", ".heic"]);
const TIMEOUT_MS = 10 * 60_000;

export const IMAGE_TO_3D_GUIDE = `${IMAGE_TO_3D_TOOL} turns one photo of a single object into a textured 3D model (GLB) with Microsoft TRELLIS.2 on Hugging Face's free GPUs. The photo leaves this PC, so first ask the user with hub_ask_choice (for example "Send this photo to Hugging Face to make a 3D model?") unless they already asked for exactly that in this conversation. It works best on one object with a plain background; thin parts such as twigs and leaves come out rough, so it is not a technical or measured model: no real scale, no small details such as buds, and the hidden side is invented. Use it for solid objects or a rough visual draft, never as the base for measuring, cutting or printing parts. To offer another run, ask with hub_ask_choice. A run takes one to five minutes and uses the user's daily free quota. Afterwards look at the returned views with read_image before describing the model, and send the GLB with hub_send_file only if the user wants the file.`;

const root = () => join(homedir(), ".dsh", "hub-3d");
const tokenPath = () => join(root(), "hf-token");
const python = () => join(root(), "venv", process.platform === "win32" ? "Scripts\\python.exe" : "bin/python");

export async function huggingFaceToken(): Promise<string | undefined> {
  try { return (await readFile(tokenPath(), "utf8")).trim() || undefined; } catch { return undefined; }
}

/** Saves the token, or removes it when empty. */
export async function saveHuggingFaceToken(token: string) {
  const value = token.trim();
  if (!value) { await rm(tokenPath(), { force: true }); return; }
  if (!/^hf_[A-Za-z0-9]{20,80}$/.test(value)) throw new Error("invalid-token");
  await mkdir(root(), { recursive: true });
  await writeFile(tokenPath(), value + "\n", { mode: 0o600 });
}

export interface ImageTo3dRequest { image: string; resolution: typeof RESOLUTIONS[number] }
export function parseImageTo3d(args: any): ImageTo3dRequest {
  const image = typeof args?.image === "string" ? args.image.trim() : "";
  if (!image || !isAbsolute(image) || !IMAGE_TYPES.has(extname(image).toLowerCase())) throw new Error("Give the absolute path of a JPEG, PNG, WebP or HEIC photo on this PC.");
  const resolution = args?.resolution === undefined ? "1024" : String(args.resolution);
  if (!(RESOLUTIONS as readonly string[]).includes(resolution)) throw new Error("resolution is 512, 1024 or 1536.");
  return { image, resolution: resolution as ImageTo3dRequest["resolution"] };
}

export interface ImageTo3dResult { glb: string; views: string[]; seconds: number }

/** Output next to the photo: <name>-3d.glb and a <name>-3d-views folder. */
export function outputPaths(image: string) {
  const stem = basename(image, extname(image));
  return { glb: join(dirname(image), `${stem}-3d.glb`), views: join(dirname(image), `${stem}-3d-views`) };
}

export async function imageTo3d(request: ImageTo3dRequest, signal?: AbortSignal): Promise<ImageTo3dResult> {
  const token = await huggingFaceToken();
  if (!token) throw new Error("No Hugging Face token yet. Ask the user to add a free read token in HUB Settings → 3D models; until then TRELLIS.2 rarely gets a GPU.");
  if (!(await stat(request.image).catch(() => undefined))?.isFile()) throw new Error("That photo does not exist on this PC.");
  const py = python();
  if (!(await stat(py).catch(() => undefined))) throw new Error(`The 3D Python environment is missing at ${dirname(dirname(py))}. Create it (python -m venv) before using this tool.`);
  await ensurePackages(py, signal);
  const script = join(root(), "trellis.py");
  await writeFile(script, TRELLIS_SCRIPT);
  const out = outputPaths(request.image);
  await mkdir(out.views, { recursive: true });
  const stdout = await run(py, ["-I", script, request.image, out.glb, out.views, request.resolution], { ...process.env, HF_TOKEN: token }, signal, TIMEOUT_MS);
  const line = stdout.trim().split(/\r?\n/).at(-1) ?? "";
  let result: any;
  try { result = JSON.parse(line); } catch { throw new Error("TRELLIS.2 gave no result. Try again later."); }
  if (!result.ok) throw new Error(result.code === "quota"
    ? "Hugging Face has no free GPU for this account right now (daily quota used or the queue is full). Try again later."
    : `TRELLIS.2 failed: ${String(result.error ?? "unknown error").slice(0, 300)}`);
  return { glb: result.glb, views: Array.isArray(result.views) ? result.views : [], seconds: Number(result.seconds) || 0 };
}

async function ensurePackages(py: string, signal?: AbortSignal) {
  try { await run(py, ["-I", "-c", "import gradio_client, trimesh, matplotlib, numpy"], process.env, signal, 60_000); }
  catch { await run(py, ["-I", "-m", "pip", "install", "-q", "gradio_client", "trimesh", "matplotlib", "numpy", "pillow"], process.env, signal, 5 * 60_000); }
}

function run(command: string, args: string[], env: NodeJS.ProcessEnv, signal: AbortSignal | undefined, timeout: number) {
  return new Promise<string>((resolve, reject) => {
    const child = spawn(command, args, { env, windowsHide: true });
    let out = "", err = "";
    const timer = setTimeout(() => { child.kill(); reject(new Error("TRELLIS.2 took longer than 10 minutes and was stopped.")); }, timeout);
    const abort = () => { child.kill(); reject(new Error("Stopped.")); };
    signal?.addEventListener("abort", abort, { once: true });
    child.stdout.on("data", d => { out += d; });
    child.stderr.on("data", d => { err = (err + d).slice(-4000); });
    child.on("error", e => { clearTimeout(timer); reject(e); });
    child.on("close", code => {
      clearTimeout(timer); signal?.removeEventListener("abort", abort);
      // The script reports its own failures as JSON on stdout (exit 2).
      if (code === 0 || code === 2) resolve(out); else reject(new Error(err.trim().split(/\r?\n/).at(-1) || `exit ${code}`));
    });
  });
}

/** Settings route: GET reports whether a token is saved, POST {token} saves or removes it. */
export function installImageTo3dSettings(ctx: any) {
  const send = (res: any, status: number, value: unknown) => { res.writeHead(status, { "content-type": "application/json", "cache-control": "no-store", "x-content-type-options": "nosniff" }); res.end(JSON.stringify(value)); };
  return ctx.webServer.register({ kind: "exact", path: "/api/hub/3d", async handler(req: any, res: any) {
    const rejection = ctx.connection.requestRejection(req);
    if (rejection || req.headers["sec-fetch-site"] === "cross-site" || req.headers["x-hub-3d"] !== "1") { send(res, rejection ?? 403, { error: "unauthorized" }); return; }
    try {
      if (req.method === "POST") {
        let body = "";
        for await (const chunk of req) { body += chunk; if (body.length > 4096) { send(res, 413, { error: "too-large" }); return; } }
        const token = JSON.parse(body || "{}").token;
        if (typeof token !== "string") { send(res, 400, { error: "bad-request" }); return; }
        try { await saveHuggingFaceToken(token); } catch { send(res, 400, { error: "invalid-token" }); return; }
      } else if (req.method !== "GET") { send(res, 405, { error: "method-not-allowed" }); return; }
      send(res, 200, { huggingFace: { configured: Boolean(await huggingFaceToken()) } });
    } catch { send(res, 500, { error: "unavailable" }); }
  } });
}

const TRELLIS_SCRIPT = String.raw`"""HUB: photo to GLB with the public TRELLIS.2 Space, plus four preview renders."""
import json, os, re, shutil, sys, time

def report(**value):
    print(json.dumps(value))
    sys.exit(0 if value.get("ok") else 2)

image, out, views_dir, resolution = sys.argv[1:5]
started = time.time()
try:
    from gradio_client import Client, handle_file
    client = Client("microsoft/TRELLIS.2", token=os.environ.get("HF_TOKEN"), verbose=False)
    client.predict(api_name="/start_session")
    prepared = client.predict(handle_file(image), api_name="/preprocess_image")
    client.predict(image=handle_file(prepared), seed=0, resolution=resolution, api_name="/image_to_3d")
    glb = client.predict(decimation_target=300000, texture_size=2048, api_name="/extract_glb")
except Exception as error:
    text = re.sub(r"<[^>]+>", "", str(error))
    busy = any(word in text.lower() for word in ("quota", "no gpu", "zerogpu"))
    report(ok=False, code="quota" if busy else "failed", error=text[:400])
shutil.copy(glb[0] if isinstance(glb, (list, tuple)) else glb, out)

def render(path, folder):
    import numpy as np, trimesh, matplotlib
    matplotlib.use("Agg")
    import matplotlib.pyplot as plt
    from mpl_toolkits.mplot3d.art3d import Poly3DCollection
    mesh = trimesh.load(path, force="mesh")
    try:
        colors = mesh.visual.to_color().vertex_colors[:, :3] / 255.0
    except Exception:
        colors = None
    faces = mesh.faces
    if len(faces) > 25000:
        faces = faces[np.random.default_rng(0).choice(len(faces), 25000, replace=False)]
    # glTF is Y-up; matplotlib is Z-up.
    v = (mesh.vertices - mesh.bounds.mean(axis=0))[:, [0, 2, 1]] * [1, -1, 1]
    size = float(np.abs(v).max()) or 1.0
    tri = v[faces]
    normal = np.cross(tri[:, 1] - tri[:, 0], tri[:, 2] - tri[:, 0])
    normal /= np.linalg.norm(normal, axis=1, keepdims=True) + 1e-9
    base = colors[faces].mean(axis=1) if colors is not None else np.full((len(faces), 3), 0.72)
    saved = []
    for name, (elev, azim) in {"front": (12, -90), "right": (12, 0), "back": (12, 90), "top": (75, -90)}.items():
        e, a = np.radians(elev), np.radians(azim)
        eye = np.array([np.cos(e) * np.cos(a), np.cos(e) * np.sin(a), np.sin(e)])
        shade = 0.4 + 0.6 * np.abs(normal @ eye)
        fig = plt.figure(figsize=(6, 6), dpi=110)
        ax = fig.add_subplot(projection="3d")
        ax.add_collection3d(Poly3DCollection(tri, facecolors=np.clip(base * shade[:, None], 0, 1), linewidths=0))
        for axis in (ax.set_xlim, ax.set_ylim, ax.set_zlim):
            axis(-size, size)
        ax.set_box_aspect((1, 1, 1))
        ax.view_init(elev=elev, azim=azim)
        ax.set_axis_off()
        file = os.path.join(folder, "view-" + name + ".png")
        fig.savefig(file, bbox_inches="tight", facecolor="white")
        plt.close(fig)
        saved.append(file)
    return saved

try:
    views = render(out, views_dir)
except Exception:
    views = []
report(ok=True, glb=out, views=views, seconds=round(time.time() - started))
`;
