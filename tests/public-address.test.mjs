import assert from "node:assert/strict";
import test from "node:test";
import { assertPublicHost, isPublicAddress, publicOnly } from "../packages/harness-overlay/src/host/public-address.ts";
import { readPage } from "../packages/harness-overlay/src/host/research-page.ts";

const answers = { "news.example": "93.184.216.34", "router.example": "192.168.1.1", "v6home.example": "fd00::1", "tail.example": "100.90.1.2" };
const resolve = async host => answers[host] ? [{ address: answers[host] }] : [];

test("a public name that points inside the home network is refused", async () => {
  await assertPublicHost("https://news.example/a", resolve);
  for (const host of ["router.example", "v6home.example", "tail.example", "unknown.example"]) await assert.rejects(assertPublicHost("http://" + host + "/", resolve));
  for (const url of ["http://127.0.0.1:9377/", "http://[::1]/", "http://[::ffff:192.168.1.1]/", "http://2130706433/"]) await assert.rejects(assertPublicHost(url, resolve));
  assert.equal(isPublicAddress("172.32.0.1"), true);
  assert.equal(isPublicAddress("172.20.0.1"), false);
});

test("a redirect from a public page into the home network is never requested", async () => {
  const asked = [];
  const site = async url => { asked.push(String(url)); return new Response(null, { status: 302, headers: { location: "http://router.example/admin" } }); };
  await assert.rejects(readPage("https://news.example/a", AbortSignal.timeout(5000), publicOnly(site, resolve), url => url), /Private network/);
  assert.deepEqual(asked, ["https://news.example/a"]);
});

test("the real network refuses this PC's own addresses", async () => {
  await assert.rejects(readPage("http://127.0.0.1:9/", AbortSignal.timeout(5000), fetch, url => url), /Private network/);
});
