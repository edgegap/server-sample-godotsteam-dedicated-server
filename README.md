# GodotSteam Server dedicated server on Edgegap

![Host GodotSteam Server on Edgegap](docs/images/card.jpg)

A minimal Godot 4 project that runs a **GodotSteam Server** dedicated server on [Edgegap](https://edgegap.com): a headless Linux server that logs on to Steam, and a Steam client that connects over ENet and must pass Steam's auth ticket check before it's let in.

Full walkthrough: **[Host a GodotSteam Server dedicated server on Edgegap](https://docs.edgegap.com/docs/sample-projects/godot/godotsteam-server)**.

Tested with Godot 4.7.2, GodotSteam Server 4.12.1 and GodotSteam 4.24 (both GDExtension, Steamworks SDK 1.65):

- 2026-11-09, on an Edgegap deployment: the server logged on to Steam, a Windows client authenticated with its Steam ticket, and the deployment stopped itself when the client left.
- 2026-11-27, with the [Edgegap Godot plugin](https://github.com/edgegap/buildtool-godot-plugin)'s `Edgegap Linux Server` preset and this repository's `Dockerfile`: the image was pushed to the Edgegap registry and deployed on Edgegap (UDP 7777 `gameport`, UDP 27015 `queryport`). The server logged on to Steam, a Windows client authenticated with its Steam ticket through the deployment's external port, and the deployment stopped itself when the client left.
- 2026-12-17, with `scripts/edgegap-setup.sh` and the plugin's API v3 flow: image pushed with short-lived registry credentials, app version created through the API, deployment reached READY, and the server logged on to Steam anonymously. On 2026-12-18 a Windows client authenticated with its Steam ticket through the deployment's external port, and the deployment stopped itself when the client left.

## What's inside

| Path | What it is |
| --- | --- |
| `net/session.gd` | One autoload for both sides. Server: `SteamServer.serverInitEx()`, `logOnAnonymous()` (or `logOn()` with a Game Server Login Token), ENet on UDP 7777, `beginAuthSession()` for every player, kicks players without a valid ticket, deletes its own Edgegap deployment when empty. Client: `Steam.steamInitEx()`, connects with ENet, sends an auth session ticket bound to the server's Steam ID. |
| `addons/edgegap/` | The Edgegap Godot plugin (API v3 registry and app-version flow), already enabled. Its **Edgegap** dock exports the server, builds the image, runs it locally, uploads it (short-lived registry credentials) and creates the app version. |
| `scripts/edgegap-setup.sh`, `.ps1` | Builds the image, pushes it with short-lived registry credentials and creates the Edgegap app and version through the API. |
| `Dockerfile` | What a Steam server needs on top of the plugin's default image: a SteamCMD stage for `steamclient.so`, and the GodotSteam Server `.so` files next to the binary. |
| `export_presets.cfg` | The plugin's `Edgegap Linux Server` preset, with the client add-on and the plugin excluded from the server. |
| `tools/fetch-godotsteam.sh` | Downloads the tested GodotSteam and GodotSteam Server GDExtensions into `addons/`. |

## Requirements

- Godot 4.4 or newer (tested 4.7.2) with the Linux export templates.
- Docker, running.
- The Steam client, running and signed in, for the game client.
- An [Edgegap account](https://app.edgegap.com/auth/register) (free tier is enough).

The sample uses Steam App ID `480` (Spacewar, Valve's test app). Replace `STEAM_APP_ID` in `net/session.gd` and `SteamAppId` in the `Dockerfile` with your own.

## Quick start

1. Download the GodotSteam add-ons (Git Bash works on Windows), then open the project in Godot:

   ```bash
   ./tools/fetch-godotsteam.sh
   ```

   Opening the project imports it. If you only use the command line, import it once first, or the exports and the client fail with `non-existent singleton 'Steam'`:

   ```bash
   godot --headless --path . --import
   ```

2. In the **Edgegap** dock, **1. Connect your Edgegap Account**: sign in.
3. **2. Build Your Game Server**: click **Export server**.
4. **3. Containerize Your Server**: set **Dockerfile path** to `Dockerfile` (the one in the project root), then click **Containerize with Docker**.
5. **4. Test Your Server Locally**: set **Docker run parameters** to `-p 7777:7777/udp`, then click **Deploy local container**. `docker logs <container>` shows `STEAM logged on steam_id=...`.
6. With Steam running, start a client:

   ```bash
   godot --path . -- --connect=127.0.0.1:7777
   ```

   The client shows `AUTHENTICATED by Steam`. Click **Terminate** in the dock when you're done.

To run the server from the editor instead, use `-- --server` as main run arguments.

## Deploy on Edgegap

### Set up with the API

Import the project once (`godot --headless --path . --import`; the editor does this when you open it), export the server (`godot --headless --export-release "Edgegap Linux Server"`), then one script builds the `Dockerfile`, pushes the image with short-lived registry credentials (deleted when it finishes) and creates the application `godotsteam-server` with a version named by the UTC time (`YYYYMMDD-HHMM`): 0.5 vCPU, 512 MB, UDP 7777 `gameport`, UDP 27015 `queryport`, 30 minutes max. Export your token (with its `token ` prefix) first:

```bash
export EDGEGAP_API_TOKEN="token <your-token>"
./scripts/edgegap-setup.sh
```

```powershell
$env:EDGEGAP_API_TOKEN = "token <your-token>"
.\scripts\edgegap-setup.ps1
```

It is safe to run again: the registry and the application are reused and each run adds a version. `EDGEGAP_APP` renames the application, `IMAGE` pushes an image you built yourself.

<details>
<summary>The same steps with curl</summary>

```bash
API=https://api.edgegap.com
H="Authorization: $EDGEGAP_API_TOKEN"

# Registry (idempotent) -> registry_host and project
curl -sX POST $API/v3/container-registry -H "$H"
# Short-lived credentials -> id, username, secret
curl -sX POST $API/v3/container-registry/short-lived-credentials -H "$H" \
  -H "Content-Type: application/json" -d '{"label":"godotsteam-setup"}'
```

```bash
echo "<secret>" | docker login registry.edgegap.com --username "<username>" --password-stdin
docker build --platform linux/amd64 -t registry.edgegap.com/<project>/godotsteam-server:<version> .
docker push registry.edgegap.com/<project>/godotsteam-server:<version>
curl -sX DELETE $API/v3/container-registry/short-lived-credentials/<id> -H "$H"
```

```bash
# Application, then the version
curl -sX POST $API/v1/app -H "$H" -H "Content-Type: application/json" \
  -d '{"name":"godotsteam-server","is_active":true,"image":"<base64 png>"}'
curl -sX POST $API/v1/app/godotsteam-server/version -H "$H" -H "Content-Type: application/json" -d '{
  "name":"<version>","is_active":true,"docker_repository":"registry.edgegap.com","registry_profile":"Edgegap",
  "docker_image":"<project>/godotsteam-server","docker_tag":"<version>","req_cpu":512,"req_memory":512,"req_video":0,"max_duration":30,
  "ports":[{"port":7777,"protocol":"UDP","to_check":false,"tls_upgrade":false,"name":"gameport"},
           {"port":27015,"protocol":"UDP","to_check":false,"tls_upgrade":false,"name":"queryport"}]}'
```

</details>

Deploy it with `POST /v1/deploy` (`app_name`, `version_name`, `ip_list`), then connect a client to the deployment's host and the external `gameport` from its status (`GET /v1/status/<request_id>`):

```bash
godot --path . -- --connect=<deployment-host>:<external-gameport>
```

### From the Edgegap dock

In the **Edgegap** dock, **5. Upload to Edgegap**: enter an application name and click **Upload image & create app version**. The plugin pushes the image with short-lived credentials and creates the app and version (UDP 7777). Then **6. Deploy a Server on Edgegap**: pick the application and version, click **Deploy to cloud**.

When the client leaves, the server stops its own deployment.

Optional version settings: the script already adds `queryport` 27015 **UDP** (verification off) for Steam server queries; add the variables `SteamAppId` (overrides the image's App ID) and `STEAM_GSLT` (a [Game Server Login Token](https://steamcommunity.com/dev/managegameservers) for a persistent server Steam ID).

## Bringing players in

Steam lists the server with the right connect address, but it records the internal query port (27015). Edgegap maps that port to a random external port, so Steam's server browser ping fails and the server shows as not responding. Bring players in with the [Edgegap Matchmaker](https://docs.edgegap.com/learn/matchmaking) or Steam lobbies (`Steam.setLobbyGameServer()`) instead. Details in the [guide](https://docs.edgegap.com/docs/sample-projects/godot/godotsteam-server).

## Notes

- With both add-ons in the project, the editor prints `SteamProjectSettings ... already registered` errors. They don't affect the server or the client. Exports ship one add-on each: exclude `addons/godotsteam_server/*` from client presets.
- The dock's fields reset when the editor restarts: set **Dockerfile path** again before you containerize. With the plugin's default Dockerfile the server fails with `non-existent singleton 'SteamServer'`.
- The `.dockerignore` keeps everything but `build/` out of the Docker build context.

## Credits

[GodotSteam and GodotSteam Server](https://godotsteam.com/) by GP Garcia and contributors (MIT), downloaded by `tools/fetch-godotsteam.sh`, not included in this repository. Steamworks and SteamCMD are provided by Valve.

## License

MIT, see [LICENSE](LICENSE).
