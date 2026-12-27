# Play OpenXR games with MetalVR

**Mullion + MetalVR** is an optional renderer for 64-bit Windows games with an OpenXR mode. [Version 17](https://github.com/metalsharp/MetalSharp-Wine/releases/tag/v17.0) of **MetalSharp Wine + FEX** and **MetalSharp Wine + Rosetta** includes [MetalVR](https://github.com/metalsharp/MetalVR). Regular Mullion stays the default. A game needs its own VR support.

## Start a session

1. Choose **MetalSharp Wine + FEX** or **MetalSharp Wine + Rosetta**. For a first test, create a separate environment so its OpenXR settings are independent of your other games.
2. On the game page, choose **Game settings → Renderer → Mullion + MetalVR**. To use it for the whole environment, choose the same renderer in **Settings → Environments**.
3. Click **Play** and choose your headset. For Quest or Steam Frame, open the ALVR client and enter the headset name it shows. Trust only your own headset on a trusted network. Peat uses a fresh ALVR configuration for each session.
4. Click **Start & Play**. If the game offers multiple launch options, choose **OpenXR**. To give a headset more time to connect, use **Start Server…** next to MetalVR first, wait for the headset to connect, then press **Play**.
5. Exit the game, then click **Stop Server**. Quitting Peat also stops the server it started.

You can try **Simulated headset** without hardware. The server renders offscreen and reports sessions in **Show Log**. No headset view appears on your Mac.

## Headsets and games

See [MetalVR’s headset guides](https://github.com/metalsharp/MetalVR/tree/main/docs/headsets) for cabling, client software and tracking requirements. Hardware support is experimental. The included server lacks libsurvive, so Vive and Index have rotation-only tracking in this build.

The upstream Windows OpenXR sample was tested with Direct3D 11, Direct3D 12 and OpenGL on both engines using the simulated headset. Physical headsets and individual games still need testing. Peat leaves game DLLs and SteamVR settings alone. OpenVR-only games need separate setup.

## Terminal

Use the same Peat installation and environment in both terminals. Replace `VR` with your environment’s name. For Peat Dev’s installed command-line link, use `peat-dev`.

```sh
peat renderer list --engine arm64-metalsharp17.0-r1
peat metalvr "VR" --driver alvr --trust 1234.client.local.
```

Replace the example name with the one in your ALVR client. For other headsets, omit `--trust` and choose `--driver rift`, `--driver lighthouse`, `--driver psvr2` or `--driver sim`. Leave this command running.

In the second terminal, launch the game with any OpenXR arguments it requires.

```sh
peat run --renderer metalvr "VR" 'C:\Games\Example\Game.exe'
```

After exiting the game, press **Control-C** in the server terminal. The app and CLI can share a session. Stop it where you started it.

## Troubleshooting

- **Missing renderer** — Check that the selected engine includes the matching Mullion files, MetalVR server and Windows OpenXR runtime. For **MetalSharp Wine + Rosetta**, use `x64-metalsharp17.0-r1` with `peat renderer list --engine`.
- **Another OpenXR runtime** — OpenXR registration applies to the whole environment. Peat refuses to replace a different runtime. It leaves an existing matching entry in place. During normal shutdown, it removes only a registration it created and only if the value still matches.
- **Server won’t start** — Only one server can listen on loopback port 37913 at a time. Close the other server, check the headset connection and read the log under the Peat library’s `logs` directory.
- **Game opens flat** — Check the game’s launch mode and wait for the headset to connect before playing. Peat gives the runtime 15 seconds to find the headset. You can set `METALVR_HEADSET_WAIT` in the game’s environment to adjust this. Close any running Steam game before switching renderers.
