# dotfiles

## Bootstrap

Bootstrap clones the public dotfiles, sets the machine name in `~/.name`, and creates a base-only `.install-recipes` plan.
Interactive runs prompt for the clone path, defaulting to `~/dotfiles`.
If a name already exists, answering `n` or pressing Enter keeps it.

Use `-y` or `--yes` to keep an existing name and use `~/dotfiles` without prompts.
On a machine without `~/.name`, use `--machine_name workstation` to supply the name and skip the prompts.
Machine names use 1–64 lowercase letters, digits, dots, underscores, or hyphens and start with a letter or digit.
After bootstrap, run the printed installer and tester commands.

### Unix

Run bootstrap with an existing Git executable and Python 3.9 or newer.
On Linux, bootstrap and the base recipe can build and install a newer Git without sudo if the available version is older than 2.36.
A build requires a C compiler, Make, Perl, `curl`, `tar`, the OpenSSL, expat, and zlib development libraries, and an installed libcurl runtime.
See the [Linux Git installer](install/resources/git.unix.py) for release selection and libcurl detection.

```bash
curl -fsSL https://raw.githubusercontent.com/budmonde/dotfiles/main/bootstrap/init.sh | bash
```

To pass options, replace the final `bash` with `bash -s -- --yes` or `bash -s -- --machine_name workstation`.

On a non-APT Unix host, see the [Unix base prerequisites](install/README.md#unix-base-prerequisites) before installing the base recipe.
After base installation, run `./test.sh --recipe base --check zsh` to verify Zsh is eligible as a login shell.
To select it, run the following command in your terminal, complete any authentication, and start a new login session.

```sh
chsh -s "$(command -v zsh)"
```

### Windows

If you need a local account and your Windows setup supports `OOBE\BYPASSNRO`, press `Shift + F10` during initial setup and run that command.
After Windows setup, run PowerShell as administrator.
The script uses WinGet to install Git and Python and starts the OpenSSH agent.

```powershell
irm https://raw.githubusercontent.com/budmonde/dotfiles/main/bootstrap/init.ps1 | iex
```

To pass options, invoke the downloaded script as a script block.

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/budmonde/dotfiles/main/bootstrap/init.ps1))) --yes
```

Use `--machine_name workstation` in place of `--yes` to name a new machine.

## Keyring

Run the common installer and tester with `--recipe keyring` in the session that will run credential-dependent commands.
Installation writes, reads, and deletes a disposable credential.
The Linux test checks the unlocked Secret Service and its client without accessing credentials.

Windows and macOS use their built-in stores.
On Linux, the recipe reuses an available Secret Service or installs GNOME Keyring and its client tools on APT-based hosts.
Without noninteractive sudo, Ubuntu 24.04 on amd64 or arm64 uses signed Ubuntu packages installed in the user’s XDG data directory and the system D-Bus tools.

If the recipe stops at the unlock check on headless Linux, run `python3 install/keyring-session.py` from the common checkout and enter the keyring passphrase.
Repeat the keyring install and test in the shell it opens, then continue setup there.
A private D-Bus session started by the launcher lasts until that shell exits.

## GitHub access

If an older installation has no `~/.name`, create it before setting up GitHub authentication.
For managed GitHub authentication and SSH key setup, complete [keyring setup](#keyring), then run the common installer and tester with `--recipe github` in the same session.
If your machine plan includes `05-github`, put `04-keyring` before it.

## Machine-local shell hooks

Use `~/.shellenv_local_before` on Unix or `~/.profile_local_before.ps1` on Windows to supply inputs such as XDG roots or PATH entries for tool discovery.
Dotfiles then fills in missing XDG roots, builds its managed PATH, and configures tools.
Use `~/.shellenv_local_after` or `~/.profile_local_after.ps1` to use that environment or override the resulting settings before shell integrations activate.

On Unix, migrate `~/.shellenv_local_early` to `~/.shellenv_local_before` and `~/.shellenv_local` to `~/.shellenv_local_after`.
On Windows, rename an existing `~/.profile_local.ps1` to `~/.profile_local_after.ps1` to keep it running at the same point in startup.

## Ubuntu GNOME desktop

From a terminal in a native Ubuntu GNOME graphical session, run `./install.sh --recipe desktop` to set up GNOME Terminal.
Caps Lock sends Escape, and Shift+Caps Lock toggles Caps Lock.
Press Super+/ to see the configured shortcuts.
Enable `50-desktop` in `.install-recipes` to include it in future runs.
Verify the setup in the same session with `./test.sh --recipe desktop`.

## Machine-local Git and SSH settings

For machine-specific Git settings, create `config.local` alongside Git’s installed `config` file, at `$XDG_CONFIG_HOME/git/config.local`.
For machine-specific SSH hosts, create `~/.ssh/config_local`.
You can also keep the SSH file at `config/ssh/config_local` in this checkout and link it to `~/.ssh/config_local` on machines that need it.
Git and SSH skip their optional files when they are absent, and the repository ignores both local files.
Avoid UTF-16, which Git and SSH reject.

## Installer Development

Dotbot recipes select and order lifecycle-aware resource installers from `install/`.
See [`install/README.md`](install/README.md) for the protocol, shared backends, version ownership, custom-script requirements, and verification commands.

## Environment Tests

Run the common environment suite from the repository root:

```text
./test.sh
```

List the named groups declared in the YAML contract:

```text
./test.sh --list-checks
```

Run one common group:

```text
./test.sh --check git
```

The Git check verifies that the executable selected by `PATH` is version 2.36 or newer.

Repeat `--check` to run a small set of groups:

```text
./test.sh --check git --check github-cli
```

On Windows, use the equivalent PowerShell entry point:

```powershell
.\test.ps1 --check git
```

Test an explicit recipe selection with the same selectors used by installation:

```text
./test.sh --recipe agentic
```

```powershell
.\test.ps1 --recipe agentic
```

Without `--recipe`,
the test launcher reads `.install-recipes` and runs the shared and platform test files for every configured recipe.
IDs,
tags,
canonical names,
and numeric ranges resolve through the same logic as installation.
The default output shows one color-coded status line for every group, expands failures to the failed primitive names, and ends with a summary.
Pass `--verbose` to add detailed diagnostics, durations, and unexpected tracebacks.
Status labels use terminal colors automatically; set `NO_COLOR` to disable them.

Set `DOTFILES_TEST_POST_HOOK` to an executable path to run it after a completed full-suite test run from either launcher, including runs with failed checks.
The hook runs in the tested repository with the resolved environment, including `ENVTEST_LOG_DIRECTORY`, `ENVTEST_MACHINE_ID`, and `DOTFILES_TEST_EXIT_CODE`.
It receives no arguments and runs without shell command parsing.
Targeted checks, listing, help, and invocation errors skip the hook.
Hook failures produce warnings and preserve the environment test's exit status.

The generic test engine is pinned as the `envtest/` submodule.
The root `orchestrate.py` control plane owns recipe selection for both installation and testing.
Its test adapter passes the selected YAML files to envtest explicitly.
Base contracts live at `recipes/00-base/test.conf.yaml` and the corresponding platform path.
Other contracts live beside their recipe fragments as `<canonical-recipe>.test.conf.yaml`.
Shared contracts contain platform-neutral checks.
Platform recipe contracts contain only assertions whose runtime behavior or setup differs by platform.
Pass `--config <path>` after the standard layers to add a machine-specific overlay.
Run `./test.sh --check ssh` to verify GitHub SSH authentication.
The SSH command is non-interactive and never accepts or writes host keys.
Other local-only credentials and snapshot publication will be added by the local suite or a later publication phase.

## Neovim Plugins to Consider

Quality of life plugins that may be worth adding:

| Plugin | Purpose |
|--------|---------|
| [nvim-autopairs](https://github.com/windwp/nvim-autopairs) | Auto-close brackets, quotes |
| [indent-blankline.nvim](https://github.com/lukas-reineke/indent-blankline.nvim) | Visual indent guides |
| [todo-comments.nvim](https://github.com/folke/todo-comments.nvim) | Highlight TODO/FIXME/NOTE comments |
| [trouble.nvim](https://github.com/folke/trouble.nvim) | Better diagnostics list |
| [harpoon](https://github.com/ThePrimeagen/harpoon) | Quick file marks/navigation |
| [undotree](https://github.com/mbbill/undotree) | Visual undo history |
| [noice.nvim](https://github.com/folke/noice.nvim) | Fancy cmdline/messages UI |
| [oil.nvim](https://github.com/stevearc/oil.nvim) | Edit filesystem like a buffer |
