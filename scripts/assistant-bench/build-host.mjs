#!/usr/bin/env node
/** Makes a throwaway copy of a staged host with the overlay's server code built from this working copy,
 * for capture.mjs. It never writes into the packages' own lib folders or the staged host.
 *
 *   node scripts/assistant-bench/build-host.mjs --host <staged runtime/host> --out <folder> */
import fs from "node:fs";
import {createRequire} from "node:module";
import {dirname, join, resolve} from "node:path";
import {parseArgs} from "node:util";
import {build} from "esbuild";

const {values: args} = parseArgs({options: {host: {type: "string"}, out: {type: "string"}}});
if (!args.host || !args.out) { console.error("Give --host and --out."); process.exit(2); }
const repo = dirname(dirname(import.meta.dirname)), overlay = join(repo, "packages/harness-overlay"), out = resolve(args.out);
const target = join(out, "node_modules/@lencx/minke-harness-overlay"), need = createRequire(join(overlay, "package.json"));
if (!fs.existsSync(join(out, "index.mjs"))) fs.cpSync(resolve(args.host), out, {recursive: true});
for (const name of ["package.json", "cordis.patch.yml", "voice"]) fs.cpSync(join(overlay, name), join(target, name), {recursive: true, filter: path => !path.includes("__pycache__")});
const common = {bundle: true, packages: "external", format: "esm", platform: "node", target: "es2022", tsconfig: join(repo, "tsconfig.json"), logLevel: "warning"};
await Promise.all([
  ...["index", "memory", "voice", "models"].map(name => build({...common, entryPoints: [join(overlay, `src/${name}.ts`)], outfile: join(target, `lib/${name}.js`)})),
  build({...common, entryPoints: [join(overlay, "src/web-search/index.ts")], outfile: join(target, "lib/web-search.js")}),
  build({...common, entryPoints: [join(overlay, "src/characters.ts")], outfile: join(target, "lib/characters.js"),
    banner: {js: 'import { createRequire as screenshotRequire } from "node:module"; const require = screenshotRequire(import.meta.url);'},
    plugins: [{name: "bundle-screenshot-decoder", setup(builder) { builder.onResolve({filter: /^(?:pngjs|ws)$/}, ({path}) => ({path: need.resolve(path)})); }}]}),
]);
console.log("Built the overlay into " + target);
