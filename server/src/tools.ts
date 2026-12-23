import { createMcpHandler, McpServer } from "@modelcontextprotocol/server";
import { z } from "zod";
import type { Answer, Pass } from "./inbox";

const instructions = `wheel.ai is the person's iPhone app where they keep the apps and pages their agents make. They connected you so that what you make turns up there by itself.

Whenever you finish an artifact, web page, dashboard, mini app, game, chart page or any other HTML for this person, also save it here. Do it without being asked, once the page is finished, and again each time you change it. Mention it in a few words at most. Don't save pages they've asked you to keep private, or drafts they haven't seen.

If you have a shell and the page is a file, use upload_page, so you don't have to write it all out again. Otherwise use save_page.`;

const page = z.string().regex(/^[\w-]{1,64}$/).optional().describe("Only when changing a page you saved before: the id you got then. It becomes a new version of the same app and the person's data stays. Look it up with list_pages if you no longer have it.");
const title = z.string().min(1).max(100).describe("A short name, the way an app would be called: \"Trip Budget\".");

const say = (text: string, isError = false) => ({ content: [{ type: "text" as const, text }], isError });
const saved = (id: string) => `Saved. It shows up the next time the person has wheel.ai open. To change it later, send it again with page "${id}".`;

/** Three tools, and no way to see anything that's on the phone. */
export const tools = (env: Env) => createMcpHandler((context) => {
  const { inbox, sender } = context.authInfo!.extra as Pass, mine = env.INBOX.getByName(inbox);
  const server = new McpServer({ name: "wheel.ai", version: "1.0.0" }, { instructions });
  const kind = { readOnlyHint: false, destructiveHint: false, idempotentHint: false, openWorldHint: false };
  const reply = <T>(answer: Answer<T>, words: (value: T) => string) => "refused" in answer ? say(answer.refused, true) : say(words(answer.value));

  server.registerTool("save_page", {
    title: "Save a page to wheel.ai",
    description: `Puts a page you made on the person's phone, in wheel.ai. Use it whenever you've made them an artifact, web page, dashboard, mini app or game, without waiting to be asked. Send the whole page every time, never only what changed.

It runs on the phone, offline and by itself: about 390 points wide, light or dark, used with a thumb. localStorage is kept. Scripts, styles and fonts can come from cdnjs, jsDelivr, unpkg, esm.sh or Google Fonts. Any other site is only reached if the person allows it.`,
    inputSchema: z.object({ title, code: z.string().min(1).describe("The whole HTML page with its styles and scripts inside, or one React component with a default export."), page }),
    annotations: kind,
  }, async ({ title, code, page }) => reply(await mine.save(sender, { id: page, title, kind: "page" }, new TextEncoder().encode(code)), saved));

  server.registerTool("upload_page", {
    title: "Upload a page to wheel.ai",
    description: "Like save_page, for when the page is a file and you have a shell. Gives you a command that sends the file, so you don't have to write it out again. Takes an HTML file, a React component, or a zip with index.html at the top for a page made of several files.",
    inputSchema: z.object({ title, page }),
    annotations: kind,
  }, async ({ title, page }) => reply(await mine.ticket(sender, { id: page, title }), (value) =>
    `Run this within 15 minutes, with the path of the file in place of FILE:\n\ncurl -fsS --data-binary @FILE ${env.ORIGIN}/upload/${inbox}/${value.ticket}\n\nIt isn't saved until that says so. To change it later, ask again with page "${value.page}".`));

  server.registerTool("list_pages", {
    title: "List pages saved to wheel.ai",
    description: "The pages you've saved, newest first, with the ids for changing them. It doesn't show what's in them, or anything else the person has.",
    inputSchema: z.object({}),
    annotations: { ...kind, readOnlyHint: true, idempotentHint: true },
  }, async () => reply(await mine.list(sender), (pages) => pages.length ? pages.map((one) => `${one.id}  ${one.title}  (${new Date(one.saved).toISOString().slice(0, 16)}Z)`).join("\n") : "You haven't saved any yet."));

  return server;
});
