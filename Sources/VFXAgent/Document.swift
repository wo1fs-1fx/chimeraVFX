import Foundation

/// AGENTS.md: how to connect, the guide, and tables of all commands. `chimeravfx docs` prints it, so it always fits the version.
extension Guide {
    static var document: String {
        let tools = { (c: MCPServer.Choice) in c.tools.map { "`\($0.op.name)`" }.joined(separator: ", ") }
        return [
            connect.replacingOccurrences(of: "{FULL}", with: tools(.full)).replacingOccurrences(of: "{BASIC}", with: tools(.basic)),
            lower(start), lower(style), lower(recipes), lower(values), tables, lower(shaders), files,
        ].joined(separator: "\n\n")
    }

    /// Headings one step down, for a part of a longer text.
    private static func lower(_ s: String) -> String { s.components(separatedBy: "\n").map { $0.hasPrefix("#") ? "#" + $0 : $0 }.joined(separator: "\n") }

    /// A command for each row. What it needs comes first and has no question mark.
    private static var tables: String {
        Op.Group.allCases.map { g in
            let rows = Op.all.filter { $0.group == g }.map { o in
                let args = (o.args.filter(\.required) + o.args.filter { !$0.required && $0.name != "comp" }).map { "`\($0.name)\($0.required ? "" : "?")`" }.joined(separator: ", ")
                return "| `\(o.name)` | \(args) | \(o.about) |"
            }
            return "### \(g.name)\n\n| command | arguments | what it does |\n|---|---|---|\n" + rows.joined(separator: "\n")
        }.joined(separator: "\n\n")
    }

    private static let connect = """
    # chimeraVFX for agents

    <!-- Made by "chimeravfx docs" from Sources/VFXAgent (Guide.swift and the table of commands). Change it there. -->

    chimeraVFX is a video editor for the Mac: a magnetic timeline, keyframes with easing, effects, titles, music. Agents
    edit in it with the `chimeravfx` command, over MCP, or over a local HTTP API. All three run the same commands on the
    same projects. With the app open, every change shows up there at once, and the person can undo it like one of their
    own; without the app the commands work on the project files. Nothing leaves the Mac.

    Working on tool calls, here or in another app? `docs/TOOL-CALLS.md` in the repository says what small models really send,
    how it is read here, and how to test that, with a model and without one.

    ## Connect

    **Command line.** The tool is inside the app, and `scripts/install.sh` links it to `~/.local/bin/chimeravfx`:

    ```bash
    /Applications/chimeraVFX.app/Contents/Helpers/chimeravfx --help
    ```

    ```bash
    chimeravfx guide                       # how to make good videos: the text below
    chimeravfx ops                         # all commands; "chimeravfx help add_clip" tells all about one
    chimeravfx create_project "Trip to Rome" format=vertical
    chimeravfx add_clip trip-to-rome '<path of a video>' in=2 duration=4
    chimeravfx add_text trip-to-rome "Rome" at=0.5 duration=3 motion="Rise, Fade Out"
    chimeravfx set trip-to-rome c2 scale=110 opacity=80%        # the ids of clips are in the answers and in read_project
    chimeravfx render_frame trip-to-rome at=1 --picture frame.jpg
    chimeravfx apply edit.json trip-to-rome      # a list of commands as one step; "-" reads standard input
    chimeravfx export_video trip-to-rome file=rome.mp4
    ```

    `--json` prints the whole reply, `--agent <name>` (or `CHIMERAVFX_AGENT`) says who makes the changes, `--offline` works on the
    files even when the app is open, `CHIMERAVFX_PROJECT` names the project for commands without one, and `CHIMERAVFX_HOME` is
    another folder for projects. `name=@file` puts in what is in a file.

    **MCP.** `chimeravfx mcp` is an MCP server on standard input and output. Claude Code:

    ```bash
    claude mcp add chimeravfx -- /Applications/chimeraVFX.app/Contents/Helpers/chimeravfx mcp
    ```

    Other clients (`mcpServers` JSON):

    ```json
    { "mcpServers": { "chimeravfx": { "command": "/Applications/chimeraVFX.app/Contents/Helpers/chimeravfx", "args": ["mcp"] } } }
    ```

    Tools: {FULL}.

    Every other command can be called by its name too, or inside `batch`. For small models `"args": ["mcp", "--tools", "basic"]` shows
    only {BASIC}. `--tools all` shows every command, `--tools add_clip,set,render_frame` just these. Pictures come back as images. The
    name of the client is the author of its changes.

    **HTTP.** While the app is open it listens on `127.0.0.1:47830`, or the next free port; `chimeravfx serve` does the same without the
    app. `~/Library/Application Support/chimeraVFX/agent.json` holds the port and a token that only the user can read. Send commands to
    `POST /v1/command` with `Authorization: Bearer <token>`, and your name in `X-Chimera-Actor`. `GET /v1/ops` describes all commands,
    `GET /v1/projects` lists the projects, `GET /v1/health` needs no token. Requests of web pages (with an `Origin`) are refused.
    Pictures are base64 in `picture`; with `Accept: image/png` or `image/jpeg` the answer is the picture itself. With
    `Accept: application/x-ndjson` progress comes in lines before the reply.

    ```python
    import json, pathlib, urllib.request

    info = json.loads((pathlib.Path.home() / "Library/Application Support/chimeraVFX/agent.json").read_text())

    def vfx(**command):
        request = urllib.request.Request(
            f"http://127.0.0.1:{info['port']}/v1/command",
            data=json.dumps(command).encode(),
            headers={"Authorization": f"Bearer {info['token']}", "Content-Type": "application/json", "X-Chimera-Actor": "my-agent"})
        return json.load(urllib.request.urlopen(request))

    project = vfx(op="create_project", name="Trip to Rome", format="vertical")["project"]
    reply = vfx(op="add_clip", project=project, media="<path of a video>", duration=4)
    print(reply["message"], reply["data"]["clip"])
    ```

    ## What comes back

    ```json
    {"ok": true, "message": "Added c2 “forum” at 0:00.00–0:04.00 on the main lane. The timeline is 0:04.00 long.",
     "project": "trip-to-rome", "data": {"clip": "c2", "clips": ["c2"], "media": "m1", "start": 0, "end": 4, "lane": 0}, "warnings": [], "changed": true}
    ```

    `message` is written to be read: it names what was made or changed, and an error (`"ok": false`) says what to do instead
    (`There is no effect “glwo”. Did you mean “Glow”?`). `warnings` tell what was ignored or looks wrong. `data` has the same ids and
    numbers for programs, and `changed` says whether a project is another way now than before. Over MCP the message and the warnings are
    the text of the result.
    """

    private static let files = """
    ## Files

    Everything is in `~/Library/Application Support/chimeraVFX`: `Projects/<id>.json` is a project (its media stay where they are),
    `Projects/<id>.history` the versions for undo, `Effects` your own effects, `Stacks` the user's own stacks of effects, `ChimeraFX`
    saved looks. Finished videos go to `~/Movies/chimeraVFX`. Use the commands rather than writing project files: they keep the timeline
    in order, lock the file against others, and can be undone. A file that was changed by hand is read again; what can't be understood in it is told.
    """
}
