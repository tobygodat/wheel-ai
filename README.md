<img src="assets/icon.svg" width="64" height="64" alt="">

# wheel.ai

An iPhone app that makes other apps. Connect an agent, say what you want, and it appears as an app with its own look, data, versions and Home Screen icon.

![A globe with pins on six places, a restaurant bill split between four friends, a Spanish flash card turned over, and a shelf of plants with two that need water](assets/apps.png)

Claude Opus 5.6 wrote these from one line each: "a 3D globe I can spin with pins on the places I've been", "Split a bill with friends", "flash cards for learning Spanish words", "Help me remember to water my plants". The data in them is made up.

## How it works

The agent has two materials, and most apps mix them:

- **Native controls.** A JavaScript file describes the app's state and what to show, using 32 primitives: lists, sheets, fields, charts, a canvas and so on. It runs in its own JavaScriptCore engine, and [`Wheel/Primitives`](Wheel/Primitives) turns what it returns into real SwiftUI controls.
- **Pages.** For the part that makes an app what it is, the agent writes HTML, CSS and JavaScript, as free as any web page. A page sits among the native controls or fills the screen. It gets its data from the script and sends back what the person does.

Each app also has a theme, so its native lists and sheets match its pages in light and dark.

A page can't reach the network, keep anything, or open a link without a tap. Its only way out is a message to the app's own script, which has to ask the person before it loads anything. The one exception is code libraries such as three.js. wheel.ai fetches those itself, only from addresses written out in the page, and keeps them on the phone. Pages the agent writes can name cdnjs. [Ones you bring in](#bringing-in-an-app) can also name other sites that hand out published code and fonts.

| Folder | What it does |
| --- | --- |
| `Wheel/Agent` | Connects to Claude, ChatGPT or any OpenAI-compatible server, and turns a request into code |
| `Wheel/Resources` | `prompt.md` is everything the agent is told. `prelude.js` is the runtime its code runs on, `page.js` the one for pages, and `web.js` what pages made elsewhere get on top |
| `Wheel/Runtime` | Runs an app, stops endless loops, tries the controls on new code, and uses it for a pretend month before you see it |
| `Wheel/Primitives` | Draws the primitives, and applies the theme |
| `Wheel/Pages` | Shows pages, keeps them off the network, and measures and tries each one before you see it |
| `Wheel/Imports` | Brings in web apps made elsewhere: unpacks them, builds React code, and stands in for what a browser or Claude would give them |
| `Wheel/Mailbox` | Collects the pages your agents make elsewhere |
| `Wheel/Look` | Takes pictures of a new app for the agent to judge, and lets you circle what you want changed |
| `Wheel/Arrange` | Lets you rearrange an app by hand, and lays that over whatever code the agent writes |
| `Wheel/Clay` | The pottery wheel, drawn with Metal |
| `Wheel/Connectors` | Signs in to services such as Linear and Notion, and runs their tools for your apps |
| `Wheel/Library` | Stores each app's code versions separately from its data, and lets one app read another's |
| `Wheel/Sharing` | Sends an app to another phone, and keeps the phones that use one together in step, nearby or through iCloud |
| `Wheel/Reminders` | Sends the notifications apps ask for, on time and with the apps closed |
| `Wheel/HomeScreen` | Lets Shortcuts open an app directly, which is how icons work |
| `server` | Where those pages wait for the phone: a Cloudflare Worker with an MCP server, and the hook for agents on a computer |

To add a primitive, name it in `prelude.js`, draw it in `NodeView.swift` and describe it in `prompt.md`.

## While it's being made

A new app takes about one and a half to two and a half minutes. The agent sends a rough sketch of the first screen ahead of the code, so there are three things to do meanwhile.

- **Layout.** Move, hide, rename and restyle the sketched parts, or ask for a change to one. It all carries over to the finished app, and later versions keep it. You can do the same to any app from its menu, under Arrange. The menu is behind the small handle on the right edge: pull it in or tap it.
- **Icons.** Choose from 49 symbols and seven background colors, or tap **Pick for me** for a random symbol. This leaves the app’s colors alone. **Use Original** brings back the symbol from the app’s code.
- **Pottery.** Start from clay, a bowl, a vase or a bottle. Shape it, choose a glaze and brush on bands or try a pattern. Fire as many pots as you like. Only **Use as Icon** changes the icon and applies the glaze as the app’s color.

To change an icon later, hold an app in the library or open its menu and choose **App Icon**. Switching to a symbol keeps your last applied pot available under **Pottery**.

<img src="assets/icons.png" width="30%" alt="Sprout on a green background in the icon picker"> <img src="assets/icons-dark.png" width="30%" alt="Orbit selected in dark mode"> <img src="assets/pottery.png" width="30%" alt="Adding stripes to a blue bottle on the pottery wheel">

![A clay pot being shaped, the same pot glazed blue and fired, the sketch of a coffee app with its button moved to the top, and the finished app in the same order and color](assets/making.png)

The time left comes from how fast the agent is writing and how long its other apps have been.

## Looking it over

Code that runs can still look wrong, and the agent can't tell from the code. So once a new app works, wheel.ai takes pictures of its real screens: in use, scrolled to the end, in light and dark, each kind of screen it opens, and the first time it's opened. The agent looks at them, fixes what's off, and gets one more look to see whether the fixes came out right.

![A trivia scoreboard whose longest team name is cut off, the same one after the agent saw that, the leader circled with a finger, and the leader with a crown and how far ahead they are](assets/looking.png)

You can swipe through the same pictures under **App** while it does. **Open Now** takes the app as it is. Anything the agent improves after that waits behind a **Show** button, so nothing moves while you're using it.

The pictures go to the agent's company. For a new app they show data the agent made up, and none of it ends up in your app. For a change they show your own data. The start of that already goes with the code. An agent that can't see pictures skips all this.

## Changing an app

Choose **Change this app** from the menu. The screen you were on shrinks into a card above the keyboard, and you can draw on it to show what you mean. Tap the card for more room.

The agent sends only the lines that change, so you don't wait for the whole app to be written again. The change goes in as soon as it works, on the screen you're on, and your data stays. Then the agent looks at how it came out, the same way as for a new app.

## Bringing in an app

If you've already made something as a web app, such as an artifact in Claude, you can use it here. Tap the arrow at the top of the library and choose a zip or an HTML file, or paste its code. Opening either kind of file with wheel.ai works too.

![The page for bringing in an app, a savings planner written in React running full screen, and a potluck list with notes on what is different here](assets/bringing.png)

To get one out of Claude, send this in the chat that made it, save the zip to Files, and choose it here:

> Give me this artifact as a zip file with everything it needs to run: every file exactly as it is, and the main page as index.html at the top.

A link isn't enough, because Claude doesn't give other apps the page behind it.

- **What runs.** Plain HTML with its own scripts, styles and pictures. React, in one file or a small Vite project, with Tailwind, Recharts, Lucide and the common shadcn parts. The code is built on the phone.
- **What it can count on.** `localStorage` and Claude's own storage and database are kept with the app's data. Downloads and sharing open the iOS sheet. Loading from a site, opening a link and asking Claude something each ask you first, once per site. The questions go to the agent you've connected, and count toward your plan or key.
- **What's different.** wheel.ai tries the app first and tells you what won't work, such as services it used through Claude. **Have Your Agent Fix It** sends the agent the code and that list. What you saved in it before doesn't come along.
- **Afterwards.** It's an app like the others, with versions, an icon and changes by your agent. When you have a newer copy, choose **Replace with Newer Files** under Versions. Your data stays, and it has to ask for its permissions again.

It's somebody else's code, so it's held to the same rules as any page here. It can't reach the network by itself, or see your other apps and services. If it has data from a service your agent isn't allowed to look at, it can't ask the agent anything.

## Pages from your agents

Connect Claude, Grok Bot, Muse, Dots or another agent once, and the pages they make for you turn up here by themselves. Each app says who made it, and the row at the top of the library shows only what came from one of them.

![The list of agents to connect, a packing list coming in from Muse, and the library showing only what Muse made](assets/agents.png)

Open **Agent**, then **Pages from Your Agents**, and pick one:

- **Agents in the cloud** get an address to add as an [MCP](https://modelcontextprotocol.io) server. A page opens to sign in, and you type the code your phone shows. An agent that can't open a page, such as Muse, gets a token instead.
- **Claude Code, Codex and Grok Build** get one command to run on your computer. It needs Node.js, on a Mac or Linux. It adds a hook that sends each artifact when it's published, and each web page the agent writes at the end of its turn, if the page works by itself. The files of a website you're building stay where they are. Add `--artifacts-only` to the end of the command to leave out the web pages. Codex asks you to allow a new hook first, under `/hooks`.

The hook sends pages without the agent having to think of it. Over MCP it's up to the agent. The server asks it to save everything it makes for you, and wheel.ai shows a line to add to the agent's own instructions so it's more likely to.

- **Changes.** When the agent changes a page, the app gets a new version and your data stays. It waits until you've closed the app. If you've changed the app here since, yours is left alone and the new page comes in as a separate app. If you deleted it, it stays deleted.
- **What it's allowed.** The same as [any app you bring in](#bringing-in-an-app). It starts with no permissions, and a new version has to ask again.
- **What the agents see.** Nothing on your phone. Each can list the names of the pages it sent, add more, and replace its own.
- **Where the pages go.** They wait on wheel.ai's server until you next open the library. Then they're deleted there, or after 30 days if you don't. The names stay, so the agent can find a page it wants to change, until you remove that agent. The pages aren't encrypted in a way that keeps them from whoever runs the server. There are no accounts: your phone makes up a key, and that's the only way into its inbox.

## When something breaks

wheel.ai tries every button before you see an app. Then a pretend person uses it for a month, on a pretend clock, which takes about a second. They fill in forms, change their mind, leave it for a week, and lose the connection now and then. That finds what one try of each button can't: a list that breaks once it's empty, or a weight that drifts each time you switch units. What's broken goes back to the agent. What's only odd, such as a button that never does anything, it gets asked about once.

Some things still go wrong later. If a tap fails, the app goes back to how it was before the tap and stays open. You can have your agent fix it from there, or carry on. If a tap sets off something that never ends, the app starts over with what you had saved, and stops if it happens again straight away.

<img src="assets/undone.png" width="30%" alt="A round of trivia scores with an alert over it: That didn't work. Everything is the way it was before. Ask Agent to Fix It, or Not Now.">

## Reminders

Ask for one ("remind me the morning before each bill") and the app lists what it wants sent, worked out from its data. The phone sends them itself, so there is no server, and they arrive with wheel.ai closed. Tapping one opens the app it came from. Mark a bill as paid and its reminder is cancelled. An app asks once before its first one, and you can turn them off under Permissions. iOS keeps 64 waiting for all your apps together, so the soonest go first.

## Connectors

Apps can use the services you connect: Linear, Notion, Todoist, Airtable and nine others, or any remote [MCP](https://modelcontextprotocol.io) server by address. You sign in on the service's own page. The sign-in stays in the phone's Keychain, and nothing goes through a wheel.ai server.

- **Reading.** An app asks once per service, then loads when you open it or pull down.
- **Changing.** Each tool that can change something asks once more, and only runs right after you tap.
- **Your agent.** It can look at a few real items while it writes an app, if you allow it for that service. Those items go to the agent's company. If you don't, changing an app that uses the service sends no pictures of it, and only the shape of what it has saved.

![A tasks app asking to read a service, listing what is due today, asking to change something, and a task ticked off](assets/tasks.png)

Claude Opus 5.6 wrote this one from "Show my tasks due today and let me tick them off". The task service behind it is a test one.

You can take any of these back from the app's menu under Permissions, or under Connectors.

To add a service to the list, give it a line in `Connector.known`. It has to let apps register themselves with a `http://127.0.0.1` return address.

## Apps that read each other

"A budget that adds up my bills and what I owe from Split" works, if you already have those two apps. The new one asks once for each app it wants to read. It can't change anything in them, and you can take it back under Permissions.

![An app called Per Day asking to read Till Payday, the four bills it brought in, and the amount left to spend each day](assets/neighbors.png)

While it makes the new app, the agent doesn't see what's in the others. It gets their names and what you asked for when you made them, and made-up data in the same shape to write against. What the new app then keeps for itself is like anything else saved in it: ask for a change later, and the start of it goes to the agent. If one of the others has read from a service your agent isn't allowed to look at, the app that reads it is treated the same way.

## Sharing

**Send a copy**, under Share in an app's menu, sends the app as a `.wheel` file through Messages, AirDrop or anything else. It has the code, the icon and what you arranged by hand. What you saved in it stays with you. Whoever opens it gets an app of their own, which starts empty and with no permissions, and which their agent can change. For an app you brought in, that's everything written in its pages too.

![The Share page of a trivia scoreboard, and the same app arriving on another phone with a button to add it](assets/sending.png)

**Use it together** gives several people the same app with the same data: a bill to split, a scoreboard, a shopping list. What one person does shows up for the others. There are two ways to do it.

**With people near you** shows a code. Someone else points their camera at it. Nothing goes through a server: the phones find each other over Wi-Fi, or directly when there is none, and only a phone that has seen the code can connect. The phone that shares it has to have the app open. Until then the others can carry on, and what they did is put together the next time.

![An invitation to use a voting app together, one person's votes, another's on a second phone, and the winner drawn from a tie](assets/together.png)

**With people anywhere** keeps the app in your iCloud and lets you invite people from Messages, Mail or a link. They need wheel.ai and an iCloud account. Nobody has to have it open for the others. What someone does without a connection goes through the next time they open wheel.ai with one.

![The people a packing list is shared with, an invitation to it on another phone, and the same list there](assets/anywhere.png)

- Only people you invite can open it. The link alone isn't enough for anyone else. Everyone in it can see who else is.
- You can remove someone. They keep a copy with what was in it, and get nothing new. Stop Sharing deletes it from iCloud, and everyone keeps a copy.
- Everyone you invite can change what's in the app, so only invite people you know. If one of them breaks it, your phone puts back what it has the next time you open it.
- It counts towards your iCloud storage. None of it goes through a server of wheel.ai's.

Either way:

- If two people change different things at once, both count. If they change the same thing, only one of the two does: the one that gets through last.
- Only the phone that shares it can have the app changed. The others get the new version by themselves, and it has to ask them for its permissions again. Through iCloud the code is signed on that phone, so nobody else who was invited can pass theirs off as the app.
- If the app has read from a service your agent isn't allowed to look at, the others' agents don't see its data either.
- Stop at any time. Everyone keeps the app with what's in it. Nearby, someone who didn't have it open at that moment isn't told, and can choose Leave and Keep a Copy under Share.

## Build

```sh
brew install xcodegen
xcodegen
open Wheel.xcodeproj
```

Needs Xcode 26.6 or later. Runs on iOS 26 and up. Run the tests with Command-U. They include eight apps written by Claude Opus 5.6 from one-line requests, a pretend service for the connectors, and a page that tries 37 ways to reach the network, once as the agent's and once as one that was brought in. One needs the simulator's own keyboard, so turn off **I/O > Keyboard > Connect Hardware Keyboard**.

The server has its own tests, which run it on your computer and play the phone, the agents and the hook:

```sh
cd server
npm install
npm test
```

To run your own, put its address in `server/wrangler.jsonc`, the two files in `server/public` and `Mailbox.server`, then `npm run deploy`. To try the app against `npm run dev`, set `mailbox.server` in a debug build's defaults.

To try Home Screen icons in a simulator, use iOS 27. Xcode signs simulator builds without a team, and iOS 26 hides shortcuts from apps like that.

To build it for a phone with your own Apple team, change the team, the bundle ID and the iCloud container in `project.yml`, and the container again in `Cloud.swift`. CloudKit makes the one record type it needs, `Piece` with a file in `content`, the first time you share something. Deploy that to production before you put it on TestFlight.

## Limits

- Claude needs an API key. Anthropic doesn't let other apps sign in with a Claude subscription. Max, Ultra and Team plans include monthly API credits that work with a key from the linked Console organization.
- "Continue with ChatGPT" uses the person's ChatGPT plan. OpenAI only allows that in open-source apps, and it hasn't been tried against the live service.
- iOS has no way for an app to add icons itself. The person adds each one from Shortcuts, in three steps shown in the app.
- GitHub, Slack, Google, Figma and Asana only accept apps they have approved, so they aren't in the list. Zapier reaches many of them.
- Some services don't label which tools only read. Their tools are treated as changes, so they need a tap each time.
- Apps don't run in the background, so nothing updates until you open one. Pages from your agents also come in only while wheel.ai is open.
- A page has to be under 15 MB to come from an agent. One an agent writes out over MCP has to be under 4 MB, and it can upload a larger one if it can run commands. Up to 100 pages from each agent can wait for you. After that the hook keeps new ones on your computer for up to 30 days and tries again, but other agents are told there's no room. ChatGPT's help pages list custom MCP servers only for Business, Enterprise and Edu plans, and Dots use the same plugins. Of the agents in the list, only Claude Code has been tried with the real thing.
- Apps can't use photos, the camera or location yet. They can read from the web once the person allows a site.
- Making an app stops about 30 seconds after wheel.ai leaves the screen. It starts again when you come back, even if wheel.ai quit in between. If wheel.ai quits three times while making the same app, it stops and asks you.
- An app shared through iCloud looks for changes while it's open. It doesn't tell you about them while it's closed.
- An app you brought in can't be used together. Its page keeps its own copy of what's saved, so two phones would undo each other's changes.
- An app you brought in can take a photo through a file button, but can't use the camera or microphone live, or send pictures to the agent. Next.js and other projects that need a server don't work.
- Games have no parts to arrange, so they get Icons and Pottery. A page counts as one part.
- A page that uses a code library needs a connection the first time, while the app is being made.

## License

[MIT](LICENSE)
