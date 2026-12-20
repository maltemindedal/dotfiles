# Windows setup

Follow this guide to install the PowerShell profile and Git configuration from this repository on a Windows machine.

## PowerShell profile

`shell/Microsoft.PowerShell_profile.ps1` configures PSReadLine inline predictions and initialises Starship. Requirements:

- For a new installation, use a patched [PowerShell 7.6 LTS](https://learn.microsoft.com/en-us/lifecycle/products/powershell). The profile remains compatible with 7.2 or later, but 7.2 is out of support.
- PSReadLine 2.2 or later, which PowerShell 7.3 and later bundle. See the [PSReadLine 2.2.6 release notes](https://devblogs.microsoft.com/powershell/psreadline-2-2-6-enables-predictive-intellisense-by-default/). PowerShell 7.2 bundles PSReadLine 2.1, which lacks both prediction options, so the profile prints two errors at every start. On 7.2, install a current PSReadLine once:

  ```powershell
  Install-Module PSReadLine -Scope CurrentUser -Force
  ```

- [Starship](https://starship.rs) on `PATH`.

## Preserve existing files

Close profile and Git configuration editors. Check the destination paths, including any links. The examples below use [File.Copy](https://learn.microsoft.com/en-us/dotnet/api/system.io.file.copy) with overwriting disabled. An existing destination stops that copy. If a file already exists, keep a private backup under a new name, compare the two files and merge only the wanted settings by hand. Never replace a link or its target without checking both. Keep your backups until you have tested the result.

Copy the profile to the path PowerShell stores in `$PROFILE`.

```powershell
git clone https://github.com/maltemindedal/dotfiles $HOME\Developer\dotfiles
New-Item -ItemType Directory -Force (Split-Path $PROFILE) | Out-Null
[System.IO.File]::Copy("$HOME\Developer\dotfiles\shell\Microsoft.PowerShell_profile.ps1", "$PROFILE", $false)
```

You can also copy the Starship config:

```powershell
New-Item -ItemType Directory -Force $HOME\.config | Out-Null
[System.IO.File]::Copy("$HOME\Developer\dotfiles\shell\starship.toml", "$HOME\.config\starship.toml", $false)
```

## Git

1. Copy the shared config and global ignore:

   ```powershell
   [System.IO.File]::Copy("$HOME\Developer\dotfiles\git\.gitconfig", "$HOME\.gitconfig", $false)
   [System.IO.File]::Copy("$HOME\Developer\dotfiles\git\.gitignore_global", "$HOME\.gitignore_global", $false)
   ```

2. For an existing `$HOME\.gitconfig.local`, skip the copy. Review the existing entries and add only the two Windows keys below if missing. Preserve existing identity, signing, includes and credential settings. Resolve any conflicts before continuing. For a new local file, copy the Windows settings. `.gitconfig` includes `~/.gitconfig.local`. The `git/.gitconfig.windows` file selects the Windows OpenSSH binaries with `core.sshCommand = ssh.exe` and `gpg.ssh.program = ssh-keygen.exe`:

   ```powershell
   [System.IO.File]::Copy("$HOME\Developer\dotfiles\git\.gitconfig.windows", "$HOME\.gitconfig.local", $false)
   ```

3. Add any further host-specific keys (for example `gpg.ssh.allowedSignersFile`) to `$HOME\.gitconfig.local`. See [Machine-specific overrides](machine-specific-overrides.md).

4. Install the [GitHub CLI](https://cli.github.com) and run `gh auth login`. `.gitconfig` uses `gh auth git-credential` as the credential helper for github.com and gist.github.com.


## Verify and recover

Start a fresh PowerShell session and check the prompt and inline predictions. Run `git config --get core.sshCommand` and `git config --get gpg.ssh.program`. Confirm your identity privately and test a signed commit in a disposable local repository with your chosen signers file. If anything fails, close the apps, preserve any newer edits and restore only the affected files from your backup. A Git pull does not update Windows copies.
