// Runs the whole thing on this machine and plays every part: the phone, an agent that signs in, one with a token, and the hook.
// With WHEEL_TEST_SERVER it does the same to one that's already running, and takes its agents out again afterwards.
import assert from "node:assert/strict";
import { spawn, spawnSync } from "node:child_process";
import { createHash, randomBytes } from "node:crypto";
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, rmSync, writeFileSync } from "node:fs";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { after, before, test } from "node:test";
import { setTimeout as wait } from "node:timers/promises";

const port = 18700 + Math.floor(Math.random() * 900), server = process.env.WHEEL_TEST_SERVER ?? `http://localhost:${port}`, folder = mkdtempSync(join(tmpdir(), "wheel-inbox-"));
let running;
const phones = [];

before(async () => {
  if (process.env.WHEEL_TEST_SERVER) return;
  running = spawn("npx", ["wrangler", "dev", "--port", port, "--inspector-port", port + 1000, "--var", `ORIGIN:${server}`, "--persist-to", folder, "--show-interactive-dev-session=false"], { stdio: ["ignore", "pipe", "pipe"], detached: true });
  let said = "";
  for (const out of [running.stdout, running.stderr]) out.on("data", (data) => { said += data; });
  for (let tries = 0; tries < 120; tries++) { try { if ((await fetch(server)).ok) return; } catch {} await wait(500); }
  throw new Error(said);
});
after(async () => {
  await Promise.all(phones.map(async (one) => { for (const { id } of (await one.look()).senders) await one.remove(id); }));
  if (running) process.kill(-running.pid);
  rmSync(folder, { recursive: true, force: true });
});

function phone() {
  const key = randomBytes(32).toString("base64url");
  const ask = async (method, path = "", body) => fetch(`${server}/inbox${path}`, { method, headers: { Authorization: `Bearer ${key}` }, body: body && JSON.stringify(body) });
  const one = {
    look: async () => (await ask("GET")).json(),
    add: async (name, token) => (await ask("POST", "/senders", { name, token })).json(),
    read: (page) => ask("GET", `/pages/${page.sender}/${page.id}`),
    done: (page) => ask("DELETE", `/pages/${page.sender}/${page.id}?seq=${page.seq}`),
    remove: (id) => ask("DELETE", `/senders/${id}`),
  };
  phones.push(one);
  return one;
}

let count = 0;
async function rpc(token, method, params = {}) {
  const headers = { "Content-Type": "application/json", Accept: "application/json, text/event-stream", Authorization: `Bearer ${token}`, "MCP-Protocol-Version": "2025-11-25" };
  const answer = await fetch(`${server}/mcp`, { method: "POST", headers, body: JSON.stringify({ jsonrpc: "2.0", id: ++count, method, params }) });
  const text = await answer.text();
  if (!answer.ok) return { status: answer.status, text };
  return JSON.parse(text.startsWith("{") ? text : text.match(/^data: (.+)$/m)[1]);
}
const call = async (token, name, args) => { const { result } = await rpc(token, "tools/call", { name, arguments: args }); return { text: result.content[0].text, isError: result.isError === true }; };

/** Signs in the way Claude and Grok do: finds the way from a 401, registers, and sends the person to a page. */
async function signIn(type) {
  const shut = await fetch(`${server}/mcp`, { method: "POST" });
  assert.equal(shut.status, 401);
  const about = await (await fetch(shut.headers.get("WWW-Authenticate").match(/resource_metadata="([^"]+)"/)[1])).json();
  const ways = await (await fetch(`${about.authorization_servers[0]}/.well-known/oauth-authorization-server`)).json();
  const back = "https://agent.example/callback";
  const client = await (await fetch(ways.registration_endpoint, { method: "POST", headers: { "Content-Type": "application/json" }, body: JSON.stringify({ client_name: "Agent <b>", redirect_uris: [back], token_endpoint_auth_method: "none" }) })).json();
  const verifier = randomBytes(32).toString("base64url"), challenge = createHash("sha256").update(verifier).digest("base64url");
  const address = `${ways.authorization_endpoint}?${new URLSearchParams({ response_type: "code", client_id: client.client_id, redirect_uri: back, code_challenge: challenge, code_challenge_method: "S256", state: "s", resource: about.resource, scope: about.scopes_supported.join(" ") })}`;
  const page = await fetch(address), html = await page.text(), cookie = page.headers.getSetCookie().map((one) => one.split(";")[0]).join("; ");
  assert.ok(html.includes("agent.example") && !html.includes("Agent <b>"));
  const enter = async (code) => { const body = new FormData(); body.set("handle", html.match(/name="handle" value="([^"]+)"/)[1]); body.set("code", code); return (await fetch(address, { method: "POST", headers: { Cookie: cookie, Origin: server }, body })).json(); };
  const answer = await type(enter), end = new URL(answer.go);
  assert.equal(end.origin + end.pathname, back);
  const tokens = await (await fetch(ways.token_endpoint, { method: "POST", body: new URLSearchParams({ grant_type: "authorization_code", code: end.searchParams.get("code"), redirect_uri: back, client_id: client.client_id, code_verifier: verifier }) })).json();
  return tokens.access_token;
}

test("an agent signs in with a code and saves a page", async () => {
  const mine = phone(), { id, code } = await mine.add("Claude");
  assert.match(code, /^[2-9A-HJ-NP-Z]{4}-[2-9A-HJ-NP-Z]{4}$/);
  assert.deepEqual((await mine.look()).senders, []);
  const token = await signIn(async (enter) => {
    // A slip doesn't mean starting over.
    assert.ok((await enter("AAAA-AAAA")).problem);
    const answer = await enter(` ${code.toLowerCase().replace("-", "")} `);
    assert.ok(answer.go, JSON.stringify(answer));
    return answer;
  });
  assert.deepEqual((await mine.look()).senders.map((one) => [one.id, one.name]), [[id, "Claude"]]);
  // The code worked once.
  assert.equal((await fetch(`${server}/connect`, { method: "POST", body: JSON.stringify({ code }) })).status, 404);

  const hello = await rpc(token, "initialize", { protocolVersion: "2025-11-25", capabilities: {}, clientInfo: { name: "t", version: "1" } });
  assert.match(hello.result.instructions, /without being asked/);
  assert.deepEqual((await rpc(token, "tools/list")).result.tools.map((tool) => tool.name).sort(), ["list_pages", "save_page", "upload_page"]);

  const page = "<!doctype html><title>Tally</title><h1>Ünï 🎡</h1>", said = await call(token, "save_page", { title: "Tally", code: page });
  const [waiting] = (await mine.look()).pages;
  assert.ok(said.text.includes(waiting.id));
  assert.deepEqual([waiting.sender, waiting.title, waiting.kind], [id, "Tally", "page"]);
  const got = await mine.read(waiting);
  assert.deepEqual([got.headers.get("Page-Seq"), got.headers.get("Page-Kind")], [String(waiting.seq), "page"]);
  assert.equal(await got.text(), page);

  // A newer one arrives while the phone is still busy with the first, and has to outlive it.
  await call(token, "save_page", { title: "Tally 2", code: page + "2", page: waiting.id });
  await mine.done(waiting);
  const [newer] = (await mine.look()).pages;
  assert.deepEqual([newer.id, newer.title], [waiting.id, "Tally 2"]);
  assert.ok(newer.seq > waiting.seq);
  await mine.done(newer);
  assert.deepEqual((await mine.look()).pages, []);
  assert.equal((await mine.read(newer)).status, 404);
  assert.match((await call(token, "list_pages", {})).text, /Tally 2/);

  // Taken off the phone, its sign-in is no use any more.
  await mine.remove(id);
  const refused = await call(token, "save_page", { title: "No", code: "<html>" });
  assert.ok(refused.isError && refused.text.includes("removed"));
});

test("the newest protocol works too", async () => {
  const { token } = await phone().add("Muse", true);
  const meta = { "io.modelcontextprotocol/protocolVersion": "2026-07-28", "io.modelcontextprotocol/clientInfo": { name: "t", version: "1" }, "io.modelcontextprotocol/clientCapabilities": {} };
  const answer = await fetch(`${server}/mcp`, { method: "POST", headers: { "Content-Type": "application/json", Accept: "application/json, text/event-stream", Authorization: `Bearer ${token}`, "MCP-Protocol-Version": "2026-07-28", "Mcp-Method": "tools/list" }, body: JSON.stringify({ jsonrpc: "2.0", id: 1, method: "tools/list", params: { _meta: meta } }) });
  assert.equal(answer.status, 200);
  assert.match(await answer.text(), /upload_page/);
});

test("an agent with a shell uploads a file, once", async () => {
  const mine = phone(), { token } = await mine.add("Muse", true), said = await call(token, "upload_page", { title: "Big" });
  const address = said.text.match(/http\S+\/upload\/\S+/)[0], big = Buffer.concat([Buffer.from([0x50, 0x4b, 3, 4]), randomBytes(4_000_000)]);
  assert.equal((await fetch(address, { method: "POST", body: Buffer.alloc(15_000_001) })).status, 413);
  assert.equal((await fetch(address, { method: "POST", body: big })).status, 200);
  assert.equal((await fetch(address, { method: "POST", body: big })).status, 422);
  const [page] = (await mine.look()).pages;
  assert.deepEqual([page.title, page.kind, page.size], ["Big", "zip", big.length]);
  assert.ok(Buffer.from(await (await mine.read(page)).arrayBuffer()).equals(big));
});

test("a full inbox says to come back, and still takes a newer version of what's in it", async () => {
  const mine = phone(), { token } = await mine.add("Claude Code", true);
  const send = async (page) => (await fetch(`${server}/pages/${page}?title=P`, { method: "POST", headers: { Authorization: `Bearer ${token}` }, body: JSON.stringify({ files: { "index.html": "PGh0bWw+" } }) })).status;
  assert.deepEqual(new Set(await Promise.all(Array.from({ length: 100 }, (_, n) => send(`p${n}`)))), new Set([200]));
  assert.equal(await send("p100"), 507);
  assert.equal(await send("p7"), 200);
  await mine.done((await mine.look()).pages[0]);
  assert.equal(await send("p100"), 200);
});

test("nobody gets into anybody else's inbox", async () => {
  const mine = phone(), other = phone(), { token, id } = await mine.add("Muse", true), theirs = await other.add("Muse", true);
  await call(token, "save_page", { title: "Mine", code: "<html>1</html>" });
  const [page] = (await mine.look()).pages;
  assert.deepEqual((await other.look()).pages, []);
  assert.equal((await other.read(page)).status, 404);
  await other.done(page); await other.remove(id);
  assert.equal((await mine.look()).pages.length, 1);
  assert.match((await call(theirs.token, "list_pages", {})).text, /haven't saved any/);
  // The other one's words with this one's inbox and name.
  const mixed = token.split(".").slice(0, 3).concat(theirs.token.split(".")[3]).join(".");
  assert.equal((await rpc(mixed, "tools/list")).status, 401);
  assert.equal((await fetch(`${server}/inbox`, { headers: { Authorization: `Bearer ${token}` } })).status, 401);
});

test("the hook sends artifacts, and pages that stand alone", async (t) => {
  const user = join(folder, "user"), base = join(user, ".wheel-ai"), work = join(user, "work"), hook = join(base, "hook.mjs");
  for (const path of [base, work, join(user, ".claude")]) mkdirSync(path, { recursive: true });
  copyFileSync(new URL("../public/hook.mjs", import.meta.url), hook);
  const settings = join(user, ".claude", "settings.json"), theirs = { model: "opus", hooks: { Stop: [{ hooks: [{ type: "command", command: "echo theirs" }] }] } };
  writeFileSync(settings, JSON.stringify(theirs, null, 4));
  const { GROK_HOOK_EVENT, CLAUDE_CONFIG_DIR, CODEX_HOME, ...clean } = process.env, env = { ...clean, HOME: user, WHEEL_SERVER: server, WHEEL_DEBUG: "1" };
  const run = (args, input, more = {}) => { const done = spawnSync("node", [hook, ...args], { env: { ...env, ...more }, input: input && JSON.stringify(input), encoding: "utf8" }); assert.equal(done.stderr, ""); return done.stdout; };
  const mine = phone(), { code } = await mine.add("Claude Code");
  assert.match(run(["connect", code]), /Connected/);
  const now = JSON.parse(readFileSync(settings, "utf8"));
  assert.equal(now.model, "opus");
  assert.equal(now.hooks.Stop.length, 2);
  assert.equal(now.hooks.Stop[0].hooks[0].command, "echo theirs");
  const matcher = new RegExp(now.hooks.PostToolUse[0].matcher);
  for (const [tool, yes] of [["Artifact", true], ["mcp__claude-artifacts__publish_files", true], ["Write", true], ["Read", false], ["mcp__claude-artifacts__read_artifact", false], ["TodoWrite", false]]) assert.equal(matcher.test(tool), yes, tool);

  const say = (tool_name, tool_input, tool_response, more) => run(["claude"], { hook_event_name: "PostToolUse", session_id: "s", cwd: work, tool_name, tool_input, tool_response }, more);
  const stop = () => run(["claude"], { hook_event_name: "Stop", session_id: "s", cwd: work });
  const pages = async (n) => { for (let tries = 0; tries < 60; tries++) { const { pages } = await mine.look(); if (pages.length >= n) return pages; await wait(100); } assert.fail(`never got ${n}: ${JSON.stringify(await mine.look())}`); };
  const files = async (page) => Object.fromEntries(Object.entries((await (await mine.read(page)).json()).files).map(([path, data]) => [path, Buffer.from(data, "base64").toString()]));
  const id = "0a1b2c3d-0000-4000-8000-0123456789ab";

  await t.test("an artifact, with the files beside it", async () => {
    writeFileSync(join(work, "page.html"), "<!doctype html><html><title>Trip</title><img src=a.svg></html>");
    writeFileSync(join(work, "a.svg"), "<svg/>");
    say("Artifact", { action: "publish", file_path: join(work, "page.html"), root: work, files: [{ path: "a.svg" }] }, { artifact_id: id, title: "Trip", url: "https://claude.ai/artifact/x" });
    const [page] = await pages(1);
    assert.equal(page.title, "Trip");
    assert.deepEqual(Object.keys(await files(page)).sort(), ["a.svg", "index.html"]);
    await mine.done(page);
  });
  await t.test("then only what changed, through the MCP tools", async () => {
    say("mcp__claude-artifacts__edit_version", { slug: id, base_version: "1", edits: [{ old_text: "Trip", new_text: "Trip $& 2" }] }, [{ type: "text", text: `{"slug":"${id}"}` }]);
    const [page] = await pages(1);
    assert.deepEqual(await files(page), { "index.html": "<!doctype html><html><title>Trip $& 2</title><img src=a.svg></html>", "a.svg": "<svg/>" });
    await mine.done(page);
  });
  await t.test("a page written as a file, once the turn ends", async () => {
    writeFileSync(join(work, "alone.html"), "<!doctype html><html><head><title>Alone</title><script src='https://unpkg.com/three'></script></head><body>1</body></html>");
    writeFileSync(join(work, "site.html"), "<!doctype html><html><script type=module src=\"/src/main.tsx\"></script></html>");
    for (const name of ["alone.html", "site.html", "page.html", "notes.md"]) say("Write", { file_path: join(work, name), content: "" }, { type: "create" });
    await wait(500);
    assert.deepEqual((await mine.look()).pages, []);
    stop();
    const [page, ...more] = await pages(1);
    assert.deepEqual([page.title, more.length], ["Alone", 0]);
    await mine.done(page);
    // Written again the same way, there's nothing new to send.
    say("Edit", { file_path: join(work, "alone.html") }, {}); stop();
    await wait(800);
    assert.deepEqual((await mine.look()).pages, []);
  });
  await t.test("nothing for a publish that failed, or that Grok Build made", async () => {
    say("Artifact", { file_path: join(work, "page.html") }, "Error: not signed in");
    say("Artifact", { file_path: join(work, "page.html") }, { artifact_id: id }, { GROK_HOOK_EVENT: "PostToolUse" });
    await wait(800);
    assert.deepEqual((await mine.look()).pages, []);
  });
  await t.test("Codex, from its patches", async () => {
    mkdirSync(join(user, ".codex"));
    run(["connect", (await mine.add("Codex")).code]);
    writeFileSync(join(work, "c.html"), "<!doctype html><html><title>From Codex</title><body></body></html>");
    const told = { session_id: "c", cwd: work };
    run(["codex"], { ...told, hook_event_name: "PostToolUse", tool_name: "apply_patch", tool_input: { command: "*** Begin Patch\n*** Add File: c.html\n+x\n*** End Patch" }, tool_response: "ok" });
    run(["codex"], { ...told, hook_event_name: "Stop" });
    const [page] = await pages(1), { senders } = await mine.look();
    assert.equal(senders.find((one) => one.id === page.sender).name, "Codex");
    await mine.done(page);
  });
  await t.test("and leaves the settings as they were", () => {
    run(["disconnect"]);
    assert.deepEqual(JSON.parse(readFileSync(settings, "utf8")), theirs);
    assert.ok(!existsSync(join(base, "agents.json")));
  });
});
