import { AuthorizationError, CimdFetchError, OAuthProvider, type OAuthHelpers } from "@cloudflare/workers-oauth-provider";
import { env as settings } from "cloudflare:workers";
import { hash, limits, secret, type Answer, type Kind, type Pass } from "./inbox";
import { codePage, plainPage } from "./pages";
import { tools } from "./tools";

export { Code, Inbox } from "./inbox";

type Services = Env & { OAUTH_PROVIDER: OAuthHelpers };
const resource = `${settings.ORIGIN}/mcp`;

const json = (value: unknown, status = 200) => Response.json(value, { status, headers: { "Cache-Control": "no-store" } });
const no = (error: string, status: number) => json({ error }, status);
const html = (body: string, status = 200, headers = new Headers()) => { headers.set("Content-Type", "text/html; charset=utf-8"); return new Response(body, { status, headers }); };

// MARK: Who it is

const bearer = (request: Request) => request.headers.get("Authorization")?.match(/^Bearer (\S+)$/i)?.[1];

/** An agent's token names the inbox and the agent, so it can be checked without looking anywhere else. */
async function pass(token: string | undefined, env: Env): Promise<Pass | null> {
  const [, inbox, sender, word] = token?.match(/^wheel\.([0-9a-f]{64})\.([\w-]+)\.([\w-]+)$/) ?? [];
  if (!inbox || !sender || !word) return null;
  return (await env.INBOX.getByName(inbox).knows(sender, word)) ? { inbox, sender } : null;
}

const alphabet = "23456789ABCDEFGHJKMNPQRSTUVWXYZ";
const newCode = () => { let code = ""; while (code.length < 8) { const byte = crypto.getRandomValues(new Uint8Array(1))[0]!; if (byte < 248) code += alphabet[byte % 31]; } return code; };
/** However it was typed: "k7qm-2xpd" and "K7QM 2XPD" are the same. */
const clean = (code: unknown) => { const text = String(code ?? "").toUpperCase().replace(/[^A-Z0-9]/g, ""); return text.length === 8 ? text : null; };
const spent = "That code isn't right, or it has run out. wheel.ai can show you a new one.";

const busy = async (request: Request, limit: RateLimit) => !(await limit.limit({ key: request.headers.get("CF-Connecting-IP") ?? "here" })).success;

/** Whatever is sent, up to a limit that holds even if it doesn't say how long it is. */
async function read(request: Request, most: number): Promise<Uint8Array | null> {
  if (Number(request.headers.get("Content-Length") ?? 0) > most) return null;
  const parts: Uint8Array[] = [];
  let size = 0;
  for await (const part of request.body ?? []) { size += part.length; if (size > most) return null; parts.push(part); }
  const whole = new Uint8Array(size);
  parts.reduce((at, part) => (whole.set(part, at), at + part.length), 0);
  return whole;
}

// MARK: The phone

async function phone(request: Request, env: Env, path: string[]): Promise<Response> {
  const key = bearer(request);
  if (!key || !/^[\w-]{43}$/.test(key)) return no("That isn't an inbox key.", 401);
  const name = await hash(key), inbox = env.INBOX.getByName(name), [what, sender, page] = path;
  const route = `${request.method} ${what ?? ""}`;
  if (route === "GET ") return json(await inbox.look());
  if (route === "POST senders") {
    if (await busy(request, env.TRIES)) return no("Too many tries. Wait a minute.", 429);
    const body = await request.json<{ name?: unknown; token?: unknown }>().catch(() => ({}) as { name?: unknown; token?: unknown });
    const title = typeof body.name === "string" ? body.name.replace(/\s+/g, " ").trim().slice(0, 40) : "";
    if (!title) return no("The agent needs a name.", 400);
    const one = { id: secret(6), name: title };
    if (body.token === true) {
      const answer = await inbox.join(one, true);
      return "refused" in answer ? no(answer.refused, 409) : json({ id: one.id, token: `wheel.${name}.${one.id}.${answer.value}` });
    }
    const code = newCode();
    await env.CODE.getByName(code).put(one, name);
    return json({ id: one.id, code: `${code.slice(0, 4)}-${code.slice(4)}` });
  }
  if (route === "DELETE senders" && sender) { await inbox.leave(sender); return json({}); }
  if (what === "pages" && sender && page) {
    if (request.method === "GET") { const found = await inbox.read(sender, page); return found ? new Response(found.bytes, { headers: { "Content-Type": "application/octet-stream", "Cache-Control": "no-store", "Page-Seq": String(found.seq), "Page-Kind": found.kind } }) : no("That page is gone.", 404); }
    if (request.method === "DELETE") { await inbox.done(sender, page, Number(new URL(request.url).searchParams.get("seq"))); return json({}); }
  }
  return no("There's nothing here.", 404);
}

// MARK: Agents

/** For the hook: a code for a token. */
async function connect(request: Request, env: Env): Promise<Response> {
  if (await busy(request, env.TRIES)) return no("Too many tries. Wait a minute.", 429);
  const body = await request.json<{ code?: unknown }>().catch(() => ({}) as { code?: unknown }), code = clean(body.code);
  const found = code && (await env.CODE.getByName(code).take());
  if (!found) return no(spent, 404);
  const answer = await env.INBOX.getByName(found.inbox).join(found.sender, true);
  return "refused" in answer ? no(answer.refused, 409) : json({ name: found.sender.name, token: `wheel.${found.inbox}.${found.sender.id}.${answer.value}` });
}

/** For the hook: a page made of files, as JSON of `{path: base64}`. */
async function send(request: Request, env: Env, page: string): Promise<Response> {
  const from = await pass(bearer(request), env);
  if (!from) return no("This agent isn't connected any more.", 401);
  if (!/^[\w-]{1,64}$/.test(page)) return no("That isn't a page's id.", 400);
  const bytes = await read(request, limits.page), title = new URL(request.url).searchParams.get("title") ?? "";
  if (!bytes) return no("The page is larger than 15 MB.", 413);
  return told(await env.INBOX.getByName(from.inbox).save(from.sender, { id: page, title, kind: "files" satisfies Kind }, bytes), (id) => json({ id }));
}

/** For agents with a shell: one file, by the address they were given for it. */
async function upload(request: Request, env: Env, [inbox, ticket]: string[]): Promise<Response> {
  if (!inbox || !/^[0-9a-f]{64}$/.test(inbox) || !ticket) return no("There's nothing here.", 404);
  const bytes = await read(request, limits.page);
  if (!bytes) return no("The page is larger than 15 MB.", 413);
  return told(await env.INBOX.getByName(inbox).redeem(ticket, bytes), (id) => new Response(`Saved to wheel.ai as page "${id}".\n`));
}

const told = <T>(answer: Answer<T>, done: (value: T) => Response) => "refused" in answer ? no(answer.refused, answer.later ? 507 : 422) : done(answer.value);

// MARK: Signing in

/** An agent sends the person here. The code on their phone says whose inbox it is, and what the agent is called. */
async function authorize(request: Request, env: Services): Promise<Response> {
  const oauth = env.OAUTH_PROVIDER;
  try {
    if (request.method === "GET") {
      const asked = await oauth.parseAuthRequest(request), details = await oauth.describeConsent(asked), consent = await oauth.beginConsent(asked);
      return html(codePage(details, consent.handle), 200, consent.headers);
    }
    const form = await request.formData(), handle = String(form.get("handle"));
    if (form.get("decision") === "deny") return new Response(null, { status: 302, headers: (await oauth.denyConsent(request, handle)).headers });
    const again = (problem: string, status: number) => json({ problem }, status);
    if (await busy(request, env.TRIES)) return again("Too many tries. Wait a minute.", 429);
    const code = clean(form.get("code")), box = code ? env.CODE.getByName(code) : null;
    // The page's own handle works once, so a mistyped code mustn't use it up.
    if (!box || !(await box.peek())) return again(spent, 404);
    const approved = await oauth.approveConsent(request, handle), found = await box.take();
    if (!found) return again(spent, 404);
    const joined = await env.INBOX.getByName(found.inbox).join(found.sender, false);
    if ("refused" in joined) return again(joined.refused, 409);
    const { redirectTo } = await oauth.completeAuthorization({
      request: approved.request, userId: found.inbox, metadata: {}, scope: approved.request.scope, props: { inbox: found.inbox, sender: found.sender.id } satisfies Pass,
      // Two agents can come from the same company, and one mustn't sign the other out.
      revokeExistingGrants: false,
    });
    approved.headers.set("Content-Type", "application/json");
    return new Response(JSON.stringify({ go: redirectTo }), { headers: approved.headers });
  } catch (error) {
    if (error instanceof AuthorizationError && error.redirectTo) return Response.redirect(error.redirectTo, 302);
    if (error instanceof AuthorizationError || error instanceof CimdFetchError) return html(plainPage("That didn't work", "This sign-in has run out or wasn't set up right. Go back to your agent and connect again."), 400);
    throw error;
  }
}

const provider = new OAuthProvider<Env>({
  apiRoute: "/mcp",
  apiHandler: {
    fetch: (request, env, ctx) => {
      const props = (ctx as ExecutionContext & { props: Pass }).props;
      return tools(env).fetch(request, { authInfo: { token: "", clientId: props.sender, scopes: [], extra: { ...props } } });
    },
  },
  defaultHandler: {
    async fetch(request, env) {
      const [first, ...rest] = new URL(request.url).pathname.split("/").slice(1), post = request.method === "POST";
      if (first === "authorize" && (post || request.method === "GET")) return authorize(request, env as Services);
      if (first === "inbox") return phone(request, env, rest);
      if (first === "connect" && post) return connect(request, env);
      if (first === "pages" && post && rest[0]) return send(request, env, rest[0]);
      if (first === "upload" && post) return upload(request, env, rest);
      if (!first) return html(plainPage("wheel.ai", "This is where your agents leave pages for wheel.ai on your iPhone. To connect one, open wheel.ai and choose Agent, then Pages from Your Agents."));
      return html(plainPage("Nothing here", "There's no page at this address."), 404);
    },
  },
  authorizeEndpoint: "/authorize",
  tokenEndpoint: "/token",
  clientRegistrationEndpoint: "/register",
  clientIdMetadataDocumentEnabled: true,
  scopesSupported: ["pages:save", "offline_access"],
  requiredScopes: ["pages:save"],
  resourceMetadata: { resource, authorization_servers: [settings.ORIGIN], resource_name: "wheel.ai" },
  // An agent that's used now and then stays connected. Removing it on the phone ends it whatever these say.
  refreshTokenIdleTTL: 365 * 86_400,
  // For agents that can't open a sign-in page. These tokens are made here too, only not by signing in.
  resolveExternalToken: async ({ token, env }) => { const props = await pass(token, env as Env); return props && { props, audience: resource }; },
});

export default {
  async fetch(request, env, ctx) {
    // Both of these leave something behind for anyone who asks. Agents in the cloud share addresses, so there's room for many.
    const path = new URL(request.url).pathname;
    if ((path === "/register" || path === "/authorize" && request.method === "GET") && (await busy(request, env.VISITS))) return no("Too many tries. Wait a minute.", 429);
    return provider.fetch(request, env, ctx);
  },
} satisfies ExportedHandler<Env>;
