import test from "node:test";
import assert from "node:assert/strict";
import {parseModelRender, rendersFolder, describeRender, MODELING_GUIDE} from "../packages/harness-overlay/src/host/modeling.ts";

test("model renders take a model path, fixed views and an optional photo overlay", () => {
  assert.deepEqual(parseModelRender({model: "C:\\Dut\\dut-v2.ply"}), {model: "C:\\Dut\\dut-v2.ply", views: ["front", "right", "top", "iso"], size: 900, realistic: false});
  const overlay = parseModelRender({model: "C:\\Dut\\tree.glb", views: [], overlay: {photo: "C:\\Dut\\fidan-5.jpg", position: [0, -2.2, 0.7], target: [0, 0, 0.65]}});
  assert.deepEqual(overlay.overlay, {photo: "C:\\Dut\\fidan-5.jpg", position: [0, -2.2, 0.7], target: [0, 0, 0.65], opacity: 0.5});
  assert.equal(parseModelRender({model: "C:\\part.step", realistic: true, size: 1600}).realistic, true);
  for (const bad of [
    {model: "dut.ply"}, {model: "C:\\a.dwg"}, {model: "C:\\a.glb", views: ["side"]}, {model: "C:\\a.glb", size: 4000},
    {model: "C:\\a.glb", views: []},
    {model: "C:\\a.glb", overlay: {photo: "C:\\p.jpg", position: [0, 0], target: [0, 0, 0]}},
    {model: "C:\\a.glb", overlay: {photo: "C:\\p.jpg", position: [0, 0, 0], target: [0, 0, 0], focalMm: 2}},
  ]) assert.throws(() => parseModelRender(bad));
  assert.match(rendersFolder("C:\\HUB Projects\\Dut\\model\\dut-v2.ply"), /dut-v2-renders$/);
});

test("the render result names the size, grid and images, and the guide keeps TRELLIS out of technical work", () => {
  const text = describeRender({images: ["C:\\r\\view-front.png"], dimensions: [0.4135, 0.5813, 1.4064], triangles: 19560, grid: 0.1, seconds: 6});
  assert.match(text, /0\.414 × 0\.581 × 1\.406/);
  assert.match(text, /grid cell 0\.1/);
  assert.match(text, /read_image: C:\\r\\view-front\.png/);
  assert.match(MODELING_GUIDE, /never use it as the base for a technical model/);
  assert.match(MODELING_GUIDE, /Keep the model parametric/);
});
