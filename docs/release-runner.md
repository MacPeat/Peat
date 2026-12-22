# Run a Peat release on a Mac

Use a trusted checkout of `main`. Before publishing, merge the new `MARKETING_VERSION` in [Config/Base.xcconfig](../Config/Base.xcconfig) and the [release notes](../CONTRIBUTING.md#publish-a-notarized-release) into `main`. The runner reads the version from the selected GitHub commit. Local edits have no effect.

| Command | Result |
| --- | --- |
| `Scripts/release-runner.sh verify` | Archive Peat, check its bundle and pinned packages. No release environment, signing secrets or uploads. |
| `Scripts/release-runner.sh publish` | Sign, notarize and publish the Xcode version on `main`. |
| `Scripts/release-runner.sh serve RUN_ID` | Pick up your own queued VirtualBuddy run from the Actions page. Check its mode and commit before starting it. |

All three commands use [`vbctl`](https://github.com/insidegui/VirtualBuddy/blob/2.3-b3/Documentation/CommandLine.md) to open VirtualBuddy in the background if needed. If an older copy is running, quit it first. You can hide VirtualBuddy during a build. Leave it running until the command exits and the disposable VM has reset. You can then quit the app between releases.

Keep the Mac awake, online and signed in until the command exits. The link it prints shows the job and its logs. Selecting `github-hosted` in [Publish notarized release](https://github.com/MacPeat/Peat/actions/workflows/release.yml) still uses GitHub's Xcode runner. Pull requests, CI and nightly tests stay on GitHub.

## Set up the Mac once

1. Use an Apple silicon Mac running macOS 27 with Xcode 27, `jq` and GitHub CLI. Sign in to `gh` on the host with permission to dispatch workflows and manage repository runners for `MacPeat/Peat`.
2. Install [VirtualBuddy 2.3 beta 3](https://github.com/insidegui/VirtualBuddy/releases/tag/2.3-b3) at `~/Applications/VirtualBuddy 2.3 Beta.app`. For another location, set `VBCTL` to the full path of its `Contents/MacOS/vbctl`. Under Settings → Security, unlock and enable command-line control. This allows other processes running as you to control VMs.
3. Create **Peat Release Setup** from Apple's stable macOS 27 restore image. Use a managed boot disk of 128 GB, 6 CPUs, 16 GB RAM and one NAT adapter. Create the local account `peatbuilder` with its own password and enable Remote Login in the guest. Keep automatic login, VirtualBuddyGuest, clipboard sharing, shared folders, tunnels, USB and sound off. Leave the guest signed out of Apple and GitHub accounts.
4. Start the setup VM. In Terminal on the Mac, run `Scripts/release-runner/setup.sh`. Check the SSH fingerprint against `ssh-keygen -lf /etc/ssh/ssh_host_ed25519_key.pub` in the guest. Enter the **guest** password when asked and review the Xcode license if prompted.
5. The script copies the selected Apple-signed Xcode and signed [GitHub CLI for macOS arm64](https://github.com/cli/cli/releases). To override either, place `Xcode.app` or `gh` in `~/Library/Application Support/Peat Release Runner/Bootstrap/`. It creates a dedicated guest SSH key and pins the guest's server key. Once tools are ready, it shuts down the setup VM, creates **Peat Release Base**, then creates **Peat Release Runner**. Run `Scripts/release-runner.sh verify` before publishing.

## What runs where

The host dispatches a manual workflow and checks its repository, workflow path, actor, branch, commit and queued job. It sends a [one-job runner configuration](https://docs.github.com/en/actions/reference/security/secure-use#using-just-in-time-runners) to the VM over SSH. The host's GitHub credentials stay on the Mac. GitHub delivers release secrets to the protected `release` job. Each attempt gets its own runner label. A guest hook checks the expected job before checkout.

[Public repositories carry risk for self-hosted runners](https://docs.github.com/en/actions/reference/security/secure-use#hardening-for-self-hosted-runners). Labels alone only route work. Use a dedicated guest, keep host files and sign-ins out of it and treat the guest as able to reach your local network. Never register the host or base VM as a runner.

**Peat Release Runner is disposable.** Its disk is reset before and after each job. Keep the read-only base. If the host loses power, check the run in Actions, shut down the disposable VM and reset it to its base before reuse. Remove an abandoned `in-use` directory under `~/Library/Application Support/Peat Release Runner/` only after confirming the helper has exited. Remove a stale offline `peat-release-<run>-<attempt>` registration in repository Settings → Actions → Runners. Cancel any unserved workflow in Actions before trying again.
