import test from "node:test";
import assert from "node:assert/strict";
import {parseChoice, choiceResult, CHOICE_GUIDE} from "../packages/harness-overlay/src/host/chat-choices.ts";
import {parseImageTo3d, outputPaths, saveHuggingFaceToken} from "../packages/harness-overlay/src/host/image-to-3d.ts";

test("a choice needs one question and two to five distinct short options", () => {
  const choice = parseChoice({question: "  Send this photo to Hugging Face?  ", options: [{label: "Yes", detail: "Uses today's free GPU quota"}, "No"]});
  assert.deepEqual(choice, {question: "Send this photo to Hugging Face?", options: [{label: "Yes", detail: "Uses today's free GPU quota"}, {label: "No"}], other: true});
  assert.equal(parseChoice({question: "Q", options: ["A", "B"], other: false}).other, false);
  assert.equal(parseChoice({question: "Q", options: ["A".repeat(80), "B"]}).options[0].label.length, 40);
  for (const bad of [{options: ["A", "B"]}, {question: "Q", options: ["A"]}, {question: "Q", options: ["A", "B", "C", "D", "E", "F"]}, {question: "Q", options: ["Yes", "yes"]}, {question: "Q", options: ["", "B"]}])
    assert.throws(() => parseChoice(bad));
  assert.match(choiceResult(false), /end your turn/);
  assert.match(choiceResult(false), /complete answer with its sources, write it now/);
  assert.match(CHOICE_GUIDE, /Never keep results back until the user answers/);
  assert.match(choiceResult(true), /say the question and the options out loud/);
  assert.match(CHOICE_GUIDE, /sending their files or photos to an outside service/);
  assert.match(CHOICE_GUIDE, /required, not optional, whenever you would otherwise end a reply with a yes\/no/);
  assert.match(CHOICE_GUIDE, /Do not ask such a question in prose/);
});

test("photo to 3D accepts absolute photo paths and writes next to the photo", async () => {
  assert.deepEqual(parseImageTo3d({image: "C:\\HUB Projects\\Dut\\fidan-1.jpg"}), {image: "C:\\HUB Projects\\Dut\\fidan-1.jpg", resolution: "1024"});
  assert.equal(parseImageTo3d({image: "C:\\a.png", resolution: "1536"}).resolution, "1536");
  for (const bad of [{image: "fidan.jpg"}, {image: "C:\\a.txt"}, {image: "C:\\a.png", resolution: "2048"}, {}]) assert.throws(() => parseImageTo3d(bad));
  const out = outputPaths("C:\\HUB Projects\\Dut\\fidan-1.jpg");
  assert.match(out.glb, /fidan-1-3d\.glb$/);
  assert.match(out.views, /fidan-1-3d-views$/);
  await assert.rejects(saveHuggingFaceToken("not-a-token"), /invalid-token/);
});
