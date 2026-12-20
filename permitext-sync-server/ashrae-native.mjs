import {createHash} from "node:crypto";
import {readFile} from "node:fs/promises";

const sha256 = bytes => createHash("sha256").update(bytes).digest("hex");

// Only the approved chapter is readable. Literal URLs also keep the three
// resources visible to deployment file tracing. Never use a client file path.
export async function serveNativeASHRAE(path, response) {
  response.setHeader("Cache-Control", "private, no-store");
  response.setHeader("X-Content-Type-Options", "nosniff");
  const match = /^code\/native\/ashrae\/([0-9a-f]{64})$/.exec(path);
  if (!match) return response.writeHead(404).end();
  try {
    const index = JSON.parse(await readFile(new URL("../NYC CC APP/permitext/Resources/CodeContent/authored/new-york-city/native-reader-index.json", import.meta.url)));
    const entries = index.entries.filter(row => row.relativePath === "2025-specialty-codes/chapters/32000013.html");
    const [entry] = entries;
    if (entries.length !== 1 || entry.eligibility.state !== "native" || !entry.passesStructuralValidation) {
      return response.writeHead(503).end();
    }
    if (entry.compressedSHA256 !== match[1]) return response.writeHead(409).end();
    const [html, bytes] = await Promise.all([
      readFile(new URL("../NYC CC APP/permitext/Resources/CodeContent/authored/new-york-city/2025-specialty-codes/chapters/32000013.html", import.meta.url)),
      readFile(new URL("../NYC CC APP/permitext/Resources/CodeContent/authored/new-york-city/2025-specialty-codes/prepared/native-reader-v1/chapters/97c69c75b0afcf7bc746043d9657123b3d20192f9608888b5619fe0b55068bfa.json.lzfse", import.meta.url))
    ]);
    if (sha256(html) !== entry.sourceSHA256 || bytes.length !== entry.compressedByteCount ||
        sha256(bytes) !== entry.compressedSHA256) return response.writeHead(503).end();
    response.writeHead(200, {"Content-Type": "application/octet-stream", "Content-Length": bytes.length});
    response.end(bytes);
  } catch {
    response.writeHead(503).end();
  }
}
