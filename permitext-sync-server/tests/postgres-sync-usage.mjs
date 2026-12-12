// A fresh, loopback-only local cluster. Never uses an environment database URL.
// Requires PostgreSQL CLI tools; no driver download or remote database access.
import assert from "node:assert/strict";
import { execFileSync } from "node:child_process";
import { createServer } from "node:net";
import { mkdtemp, rm } from "node:fs/promises";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { prepareUsage, storeDailyUsage, readDailyUsage } from "../sync-usage.mjs";
const scratch = await mkdtemp(join(tmpdir(), "permitext-sync-pg-")), directory = join(scratch, "db");
const listener = createServer(); await new Promise(resolve => listener.listen(0, "127.0.0.1", resolve));
const port = listener.address().port; await new Promise(resolve => listener.close(resolve));
const literal = value => value == null ? "NULL" : `'${String(value).replaceAll("'", "''")}'`;
const psql = statement => execFileSync("psql", ["-X", "-h", "127.0.0.1", "-p", String(port), "-U", "spend_test", "-d", "postgres", "-tA", "-v", "ON_ERROR_STOP=1"],
  { input: statement, encoding: "utf8", stdio: ["pipe", "pipe", "pipe"] });
let running = false;
try {
  execFileSync("initdb", ["-D", directory, "--username=spend_test", "--auth=trust", "--no-locale"], { stdio: "pipe" });
  execFileSync("pg_ctl", ["-D", directory, "-l", join(scratch, "postgres.log"), "-o", `-h 127.0.0.1 -p ${port} -k ${scratch}`, "-w", "start"], { stdio: "pipe" });
  running = true;
  const sql = (parts,...args) => {
    const query = parts.reduce((text,part,i) => text + (i ? literal(args[i-1]) : "") + part, "");
    if (!query.startsWith("SELECT")) return psql(query);
    return JSON.parse(psql("SELECT json_agg(a) FROM (" + query + ") a"));
  };
  await prepareUsage(sql);
  await prepareUsage(sql);
  const row = {day:"2026-12-12",principal:"test",checks:1,unchanged:1,bytes:500,queries:3,failures:0};
  await storeDailyUsage(sql,row);
  await storeDailyUsage(sql,row);
  await storeDailyUsage(sql,{...row,day:"2026-10-01"});
  assert.deepEqual(await readDailyUsage(sql,"2026-12-01"),
    [{principal:"test",requests:2,checks:2,unchanged:2,failures:0,bytes:1000,queries:8}]);
  console.log("Daily PostgreSQL usage counters and date filtering passed.");
} finally {
  if (running) execFileSync("pg_ctl", ["-D", directory, "-m", "fast", "-w", "stop"], { stdio: "pipe" });
  await rm(scratch, { recursive: true, force: true });
}
