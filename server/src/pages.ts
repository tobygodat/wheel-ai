import type { ConsentDescription } from "@cloudflare/workers-oauth-provider";

const escape = (value: string) => value.replace(/[&<>"']/g, (char) => `&#${char.charCodeAt(0)};`);

const style = `
  :root { color-scheme: light dark; --ground: #f2f2f7; --card: #fff; --text: #000; --quiet: #6c6c70; --line: #d1d1d6; --bad: #c4261d }
  @media (prefers-color-scheme: dark) { :root { --ground: #000; --card: #1c1c1e; --text: #fff; --quiet: #98989f; --line: #3a3a3c; --bad: #ff6961 } }
  * { box-sizing: border-box; margin: 0 }
  body { font: 17px/1.45 -apple-system, system-ui, sans-serif; background: var(--ground); color: var(--text); min-height: 100dvh; display: grid; place-items: center; padding: 24px }
  main { width: 100%; max-width: 400px; background: var(--card); border-radius: 24px; padding: 32px 28px }
  h1 { font-size: 22px; line-height: 1.25; margin-bottom: 10px; text-wrap: balance }
  p { color: var(--quiet); overflow-wrap: anywhere } small { display: block; margin-top: 20px; color: var(--quiet); font-size: 13px; overflow-wrap: anywhere }
  label { display: block; margin: 24px 0 8px; font-weight: 600 }
  input[name=code] { width: 100%; font: 600 26px/1 ui-monospace, monospace; letter-spacing: .12em; text-align: center; text-transform: uppercase; padding: 16px 8px; border: 1px solid var(--line); border-radius: 14px; background: transparent; color: inherit }
  input::placeholder { color: var(--line) } :focus-visible { outline: 2px solid var(--text); outline-offset: 2px }
  #problem { color: var(--bad); min-height: 1.45em; margin-top: 8px; font-size: 15px }
  button { font: inherit; font-weight: 600; width: 100%; padding: 14px; border-radius: 14px; border: 0; cursor: pointer; background: var(--text); color: var(--card); margin-top: 8px }
  button[value=deny] { background: none; color: var(--quiet); font-weight: 400 } button:disabled { opacity: .5 }`;

const page = (title: string, body: string) => `<!doctype html><html lang="en"><meta charset="utf-8"><meta name="viewport" content="width=device-width, initial-scale=1"><title>${escape(title)}</title><style>${style}</style><main>${body}</main></html>`;

export const plainPage = (title: string, words: string) => page(title, `<h1>${escape(title)}</h1><p>${escape(words)}</p>`);

/** The agent's name here is whatever it calls itself. Where the sign-in goes is a fact, so that's on the page as well. */
export function codePage(details: ConsentDescription, handle: string): string {
  const name = escape(details.clientName);
  return page("Connect to wheel.ai", `
    <h1>Let ${name} put pages in your wheel.ai?</h1>
    <p>It can add pages and change the ones it added. It can't see your apps or anything you've saved.</p>
    <form method="post">
      <input type="hidden" name="handle" value="${escape(handle)}">
      <label for="code">Code from your iPhone</label>
      <input id="code" name="code" placeholder="XXXX-XXXX" autocomplete="off" autocapitalize="characters" spellcheck="false" maxlength="12" autofocus aria-describedby="problem">
      <p id="problem" role="alert"></p>
      <button value="allow">Connect</button><button value="deny" formnovalidate>Cancel</button>
    </form>
    <small>${details.redirectIsLoopback ? "This connects an app on this computer. Only go on if you just started it there." : `Goes back to ${escape(details.redirectHost)}.`}${details.clientDomain ? "" : " wheel.ai hasn't checked that name."}</small>
    <script>
      const form = document.querySelector("form"), problem = document.getElementById("problem");
      form.addEventListener("submit", async (event) => {
        if (event.submitter?.value === "deny") { form.append(Object.assign(document.createElement("input"), { type: "hidden", name: "decision", value: "deny" })); return; }
        event.preventDefault();
        const button = form.querySelector("button"); button.disabled = true; problem.textContent = "";
        try {
          const answer = await fetch(location.href, { method: "POST", body: new FormData(form) }), body = await answer.json();
          if (body.go) return location.assign(body.go);
          problem.textContent = body.problem;
        } catch { problem.textContent = "That didn't work. Connect again from your agent."; }
        button.disabled = false;
      });
    </script>`);
}
