// The hook's own part, against a server that does whatever a test needs: fill up, fail, or take its time.
import assert from "node:assert/strict";
import { spawnSync } from "node:child_process";
import { copyFileSync, existsSync, mkdirSync, mkdtempSync, readFileSync, readdirSync, realpathSync, rmSync, utimesSync, writeFileSync } from "node:fs";
import { createServer } from "node:http";
import { tmpdir } from "node:os";
import { join } from "node:path";
import { test } from "node:test";
import { setTimeout as wait } from "node:timers/promises";

/** A computer with the hook on it. `answer` gets each page's title and says which status it gets, and when. */
async function computer(t, answer) {
  const user = realpathSync(mkdtempSync(join(tmpdir(), "wheel-hook-"))), base = join(user, ".wheel-ai"), hook = join(base, "hook.mjs"), came = [];
  let open = 0;
  mkdirSync(base);
  copyFileSync(new URL("../public/hook.mjs", import.meta.url), hook);
  const server = createServer(async (request, response) => {
    let text = "";
    for await (const part of request) text += part;
    const page = Buffer.from(JSON.parse(text).files["index.html"], "base64").toString();
    came.push({ title: new URL(request.url, "http://x").searchParams.get("title"), page, token: request.headers.authorization.slice(7), alone: open++ === 0 });
    const status = await answer(came.at(-1), came.length);
    open--;
    response.writeHead(status).end("{}");
  });
  await new Promise((done) => server.listen(0, "127.0.0.1", done));
  t.after(async () => { server.closeAllConnections(); server.close(); await wait(300); rmSync(user, { recursive: true, force: true }); });
  const { GROK_HOOK_EVENT, CLAUDE_CONFIG_DIR, CODEX_HOME, ...env } = process.env, config = join(base, "agents.json");
  const run = (args, input) => { const done = spawnSync("node", [hook, ...args], { env: { ...env, HOME: user, WHEEL_DEBUG: "1" }, input: input && JSON.stringify(input), encoding: "utf8" }); assert.equal(done.stderr, ""); };
  const connect = (token) => writeFileSync(config, JSON.stringify({ claude: { server: `http://127.0.0.1:${server.address().port}`, token } }));
  const stop = () => run(["claude"], { hook_event_name: "Stop", session_id: "s", cwd: user });
  connect("one");
  return {
    user, base, hook, came, connect, stop, run,
    connected: () => Object.keys(JSON.parse(readFileSync(config, "utf8"))),
    waiting: () => existsSync(join(base, "outbox")) ? readdirSync(join(base, "outbox")).length : 0,
    write(name, words) {
      writeFileSync(join(user, `${name}.html`), `<!doctype html><html><title>${name}</title><body>${words}</body></html>`);
      run(["claude"], { hook_event_name: "PostToolUse", session_id: "s", cwd: user, tool_name: "Write", tool_input: { file_path: join(user, `${name}.html`) }, tool_response: {} });
      stop();
    },
    async until(what) { for (let tries = 0; tries < 100; tries++) { if (what()) return; await wait(50); } assert.fail(`${what} never happened`); },
    // The sender lets go of this when it's done.
    async quiet() { await wait(150); await this.until(() => !existsSync(join(base, "sending"))); await wait(100); },
  };
}

test("a page the inbox has no room for waits, and goes later", async (t) => {
  let status = 507;
  const mac = await computer(t, () => status);
  mac.write("Trip", "1");
  await mac.until(() => mac.came.length === 1); await mac.quiet();
  assert.equal(mac.waiting(), 1);
  // Not over and over.
  mac.stop(); mac.write("Trip", "1"); await mac.quiet();
  assert.equal(mac.came.length, 1);
  status = 200;
  const before = new Date(Date.now() - 11 * 60_000);
  utimesSync(join(mac.base, "tried"), before, before);
  mac.stop();
  await mac.until(() => mac.came.length === 2 && mac.waiting() === 0); await mac.quiet();
  // It arrived, so the same thing doesn't go again.
  mac.write("Trip", "1"); await mac.quiet();
  assert.equal(mac.came.length, 2);
});

test("an older version never arrives after a newer one", async (t) => {
  const mac = await computer(t, async (_, count) => { await wait(count === 1 ? 1200 : 0); return 200; });
  mac.write("Trip", "1");
  await mac.until(() => mac.came.length === 1);
  mac.write("Trip", "2"); mac.write("Other", "1");
  await mac.until(() => mac.came.length === 3 && mac.waiting() === 0);
  assert.deepEqual(mac.came.map(({ title, page, alone }) => [title, page.match(/<body>(\d)/)[1], alone]), [["Trip", "1", true], ["Trip", "2", true], ["Other", "1", true]]);
});

test("one that fails doesn't hold up the rest", async (t) => {
  const mac = await computer(t, ({ title }) => title === "Bad" ? 500 : 200);
  mac.write("Bad", "1"); await mac.quiet();
  mac.write("Good", "1");
  await mac.until(() => mac.came.some(({ title }) => title === "Good")); await mac.quiet();
  assert.equal(mac.waiting(), 1);
});

test("a refusal ends only the connection it was about", async (t) => {
  let mac;
  mac = await computer(t, ({ token }) => { if (token === "one") mac.connect("two"); return token === "two" ? 200 : 401; });
  mac.write("Trip", "1");
  await mac.until(() => mac.came.length === 1); await mac.quiet();
  assert.deepEqual([mac.connected(), mac.waiting()], [["claude"], 1]);
  mac.write("Other", "1");
  await mac.until(() => mac.waiting() === 0);
  mac.connect("three"); mac.write("Third", "1");
  await mac.until(() => mac.connected().length === 0);
});

test("taking it out leaves everything else as it was", async (t) => {
  const mac = await computer(t, () => 200), file = join(mac.user, ".claude", "settings.json");
  mkdirSync(join(mac.user, ".claude"));
  const theirs = '{ "hooks": {"Stop": [{"hooks": [{"type":"command","command":"say done"}]}] } }';
  writeFileSync(file, theirs);
  mac.run(["disconnect"]);
  assert.equal(readFileSync(file, "utf8"), theirs);
  assert.deepEqual(readdirSync(join(mac.user, ".claude")), ["settings.json"]);
  // Theirs beside ours, in one group.
  const both = (hooks) => JSON.stringify({ hooks: { Stop: [{ hooks }] } }), say = { type: "command", command: "say done" };
  writeFileSync(file, both([{ type: "command", command: `node "${mac.hook}" claude` }, say]));
  mac.run(["disconnect"]);
  assert.deepEqual(JSON.parse(readFileSync(file, "utf8")), JSON.parse(both([say])));
  assert.deepEqual(readdirSync(mac.base), ["hook.mjs"]);
});
