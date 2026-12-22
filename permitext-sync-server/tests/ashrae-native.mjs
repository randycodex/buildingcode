import assert from "node:assert/strict";
import {readFile} from "node:fs/promises";
import {createServer} from "node:http";
import {once} from "node:events";
import {handleRequest} from "../app.mjs";

const root = new URL("../../NYC CC APP/permitext/Resources/CodeContent/authored/new-york-city/", import.meta.url);
const index = JSON.parse(await readFile(new URL("native-reader-index.json", root)));
const entry = index.entries.find(row => row.relativePath === "2025-specialty-codes/chapters/32000013.html");
const expected = await readFile(new URL(entry.documentPath, root));
const server = createServer(handleRequest);
server.listen(0, "127.0.0.1");
await once(server, "listening");
try {
  const base = "http://127.0.0.1:" + server.address().port + "/code/native/ashrae/";
  for (const [suffix, status] of [[entry.compressedSHA256, 200], ["0".repeat(64), 409], ["other", 404], ["other/file", 404]]) {
    const res = await fetch(base + suffix);
    assert.equal(res.status, status);
    assert.match(res.headers.get("cache-control"), /no-store/);
    const body = Buffer.from(await res.arrayBuffer());
    if (status === 200) {
      assert.equal(res.headers.get("content-type"), "application/octet-stream");
      assert.ok(expected.equals(body));
    } else assert.equal(body.length, 0);
  }
  console.log("PASS native ASHRAE, exact bytes, no-store, stale and unknown paths rejected");
} finally {
  server.close();
}
