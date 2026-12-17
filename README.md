# dotfiles

Shell, editor, and development tool configuration for Unix and Windows.

## Bootstrap

Bootstrap clones the public dotfiles into a new directory (default `~/dotfiles`), records the machine name in `~/.name`, and creates a base-only `.install-recipes` plan.
For unattended setup, use `--machine_name workstation` on a new machine or `--yes` to reuse an existing name.

### Unix

Start with Git and Python 3.9 or newer.
On Linux with Git older than 2.36, bootstrap builds Git without sudo.
The build requires a C compiler, Make, Perl, curl, tar, the OpenSSL, expat, and zlib development libraries, and the libcurl runtime.
On non-APT hosts, check the [Unix base prerequisites](install/README.md#unix-base-prerequisites).

```bash
curl -fsSL https://raw.githubusercontent.com/budmonde/dotfiles/main/bootstrap/init.sh | bash
```

To pass options, replace the final `bash` with `bash -s -- --yes` or `bash -s -- --machine_name workstation`.
From the new checkout, run `./install.sh`, start a new shell, and run `./test.sh`.
To make Zsh your login shell, run `./test.sh --recipe base --check zsh`, then `chsh -s "$(command -v zsh)"` and start a new login session.

### Windows

Run bootstrap in an administrator PowerShell session with WinGet available.

```powershell
irm https://raw.githubusercontent.com/budmonde/dotfiles/main/bootstrap/init.ps1 | iex
```

To pass options, invoke the script as a script block (`--machine_name workstation` can replace `--yes`).

```powershell
& ([scriptblock]::Create((irm https://raw.githubusercontent.com/budmonde/dotfiles/main/bootstrap/init.ps1))) --yes
```

From the new checkout, run `.\install.ps1` and `.\test.ps1`, then reopen PowerShell to load the installed profile.

## GitHub access

After installing the base, run the keyring and GitHub recipes from the checkout in the same session.
For browser authorization, paste the device code from the clipboard.
If the browser or clipboard is unavailable, follow the manual command printed by the installer and rerun the recipe.
The installer registers the SSH key under the machine name from `~/.name`.
If an older installation lacks this file, create it before running the recipe.
The tests verify the keyring, CLI login, and SSH access to GitHub.

```bash
./install.sh --recipe keyring github
./test.sh --recipe keyring github
```

```powershell
.\install.ps1 --recipe keyring github
.\test.ps1 --recipe keyring github
```

If the keyring is locked on headless Linux, run `python3 install/keyring-session.py` from the checkout and enter the keyring passphrase.
Repeat the install and test in the shell it opens and continue credential-dependent work there.

## Machine-local shell hooks

Set XDG roots or PATH inputs in `~/.shellenv_local_before` (Unix) or `~/.profile_local_before.ps1` (Windows).
Use `~/.shellenv_local_after` or `~/.profile_local_after.ps1` for overrides that need the managed environment.

## Machine-local Git and SSH settings

Put Git settings in `$XDG_CONFIG_HOME/git/config.local` and SSH host entries in `~/.ssh/config_local`.
Avoid UTF-16 because Git and SSH cannot reliably read settings in that encoding.

## Environment tests

The installer and tester read `.install-recipes`.
Choose additional recipes from the [example plan](.install-recipes.example) and keep them in numeric order.
Use `--recipe` with either launcher to run a subset.
Run `./test.sh --list-checks` to list the selected groups, `--check git` to run the Git group, or `--verbose` for diagnostics.
On Windows, use `.\test.ps1` with the same options.

When `DOTFILES_MACHINE_ID` and `ENVTEST_LOG_DIRECTORY` are set, each selected recipe records changes in `<log-directory>/<machine-id>/dotfiles/<recipe-name>.jsonl`.
The full plan and `--recipe dev` both use the numbered recipe name, so they update the same `dotfiles/10-dev.jsonl` history.
Targeted checks and listings leave histories untouched.

Set `DOTFILES_TEST_POST_HOOK` to an executable path to run it once after all selected recipes finish, including when checks fail.
The hook takes no arguments and runs in the checkout with the test environment and the combined `DOTFILES_TEST_EXIT_CODE`.
Targeted checks, listing, help, and invocation errors skip the hook.
A hook failure preserves the test exit status.

For recipe structure, resource installers, and their verification commands, see the [installer guide](install/README.md).
