{ config, pkgs, lib, username, userHome, worktrunk-pkg, agent-skills, mattpocock-skills, ... }:

let
  linear-tui = pkgs.buildGoModule {
    pname = "linear-tui";
    version = "unstable-2024-12-25";

    src = pkgs.fetchFromGitHub {
      owner = "Boostly";
      repo = "linear-tui";
      rev = "b3fc9bab6b02ca3ba4c77da85dfed9a666024aa0";
      hash = "sha256-DMD2OVLUfiFDGhHeBkN+aN7gHCj4cWhGhBm33vUfXCY=";
    };

    vendorHash = "sha256-eRqZXgJR9woZDqh+LAL30EqnJV2vMBPh0aO6EicsUus=";

    meta = with pkgs.lib; {
      description = "A TUI for Linear";
      homepage = "https://github.com/Boostly/linear-tui";
      license = licenses.mit;
      mainProgram = "linear-tui";
    };
  };

  leetgo = pkgs.buildGoModule {
    pname = "leetgo";
    version = "1.4.17";

    src = pkgs.fetchFromGitHub {
      owner = "j178";
      repo = "leetgo";
      rev = "v1.4.17";
      hash = "sha256-FxXU1A9pnVMzD0fTo2QgZvZYC40UwHlJja69WCCXD0k=";
    };

    vendorHash = "sha256-ODSzzEj7r8itbsEeXutLyXxGZ/7q7BZbGQ1kRN4RSfc=";

    subPackages = [ "." ];
    ldflags = [ "-s" "-w" "-X" "github.com/j178/leetgo/constants.Version=1.4.17" ];

    meta = with pkgs.lib; {
      description = "Better LeetCode CLI for geeks";
      homepage = "https://github.com/j178/leetgo";
      license = licenses.mit;
      mainProgram = "leetgo";
    };
  };

  # Auto-balance panes: even-horizontal for <=3 panes, tiled for 4+.
  # Shared by the split/exit hooks and the kill-pane binding so the layout
  # logic stays in one place.
  tmuxRebalanceLayout =
    "if-shell -F '#{<=:#{window_panes},3}' 'select-layout even-horizontal' 'select-layout tiled'";
in
{
  home.username = username;
  home.homeDirectory = userHome;

  home.stateVersion = "24.05";

  # `man home-configuration.nix` を生成しない。生成には nixpkgs の
  # nixosOptionsDoc が使われ、その options.json が nixpkgs の store path を
  # string context なしで参照するため、rebuild のたびに
  # "Using 'builtins.derivation' ... without a proper context" 警告が出る。
  # 上流（nixpkgs 側）の問題で手元では直せないので、man ページを諦めて黙らせる。
  # オプション一覧は web の Home Manager マニュアルで引ける。
  manual.manpages.enable = false;

  home.packages = with pkgs; [
    # Development tools
    buf
    codex
    postgresql
    cookiecutter
    gws
    copier
    fzf
    glow
    livekit
    livekit-cli
    mise
    mkcert
    nss.tools
    prek
    shellcheck
    (google-cloud-sdk.withExtraComponents [google-cloud-sdk.components.gke-gcloud-auth-plugin])
    jless
    jq
    just
    jwt-cli
    tree
    watch
    yq

    # Network tools
    cloudflared
    curl
    # eternal-terminal: reconnectable remote shell (client `et` + `etserver`).
    # etserver is auto-started on login on the dev pod (see home-linux.nix);
    # connect from a client with the `dev` command defined below.
    eternal-terminal
    grpcurl
    mtr
    nmap
    rsync
    wget

    # Git
    delta
    gh
    ghq
    git-lfs
    lazygit
    worktrunk-pkg

    # System tool alternatives
    bat
    btop
    duf
    dust
    eza
    fd
    ripgrep
    tlrc
    tre

    # Programming languages
    bun
    go
    jdk
    nodejs_22
    pnpm
    poetry
    python3
    python3Packages.huggingface-hub
    rustup
    uv

    # Kubernetes tools
    k9s
    kubectl
    kubectx
    kubernetes-helm
    stern

    # Custom packages
    leetgo
    linear-tui

    # difit: GitHub-style local diff viewer
    (writeShellScriptBin "difit" ''
      exec ${pkgs.nodejs_22}/bin/npx --yes difit "$@"
    '')

    # dev: connect to the dev pod over Eternal Terminal (reconnectable) and land
    # in its tmux. Named after the destination, not the transport, so the
    # command can stay the same if the mechanism changes — and after the pod
    # rather than the homelab it runs in, matching the `dev` ssh host, so
    # `ssh dev` is the raw shell and `dev` is the tmux one. This is the ONLY
    # thing that starts tmux on dev. A real command (not a shell alias) so it
    # also works non-interactively (terminal startup commands, scripts) and in
    # any shell.
    # - `et dev` resolves HostName/User/IdentityFile via `ssh -G dev`.
    # - --telemetry=false: the et client defaults telemetry on.
    # - --terminal-path: et launches etterminal over a non-login ssh shell that
    #   lacks ~/.nix-profile/bin on PATH, so point at its absolute path on dev.
    # - `attach || new-session`: attach to the most-recent existing session of any
    #   name, else create "main" (new-session -A only matches the exact name).
    (writeShellScriptBin "dev" ''
      exec ${pkgs.eternal-terminal}/bin/et \
        --telemetry=false \
        --terminal-path /home/takuya-a/.nix-profile/bin/etterminal \
        dev -c 'tmux attach || tmux new-session -s main'
    '')

    # playwright-cli: Playwright CLI for coding agents
    (writeShellScriptBin "playwright-cli" ''
      exec ${pkgs.nodejs_22}/bin/npx --yes @playwright/cli "$@"
    '')

    # tmux helper: show git branch or basename for window status
    (writeShellScriptBin "tmux-window-info" ''
      path="$1"
      max=24
      branch=$(cd "$path" && git rev-parse --abbrev-ref HEAD 2>/dev/null)
      if [ -n "$branch" ]; then
        repo=$(cd "$path" && basename "$(git rev-parse --show-toplevel)")
        result="$repo:$branch"
      else
        result=$(basename "$path")
      fi
      if [ "''${#result}" -le "$max" ]; then
        echo "$result"
      else
        echo "''${result:0:$((max-1))}…"
      fi
    '')

    # tmux helper: show git branch or truncated path in pane border
    (writeShellScriptBin "tmux-pane-info" ''
      path="$1"
      width="$2"

      # Try git branch first
      branch=$(cd "$path" && git rev-parse --abbrev-ref HEAD 2>/dev/null)
      if [ -n "$branch" ]; then
        echo "$branch"
        exit 0
      fi

      # Fall back to truncated directory path
      p="''${path/#$HOME/~}"
      max=$(( width / 3 ))
      [ "$max" -lt 10 ] && max=10
      if [ "''${#p}" -le "$max" ]; then
        echo "$p"
      else
        echo "…''${p: -$(( max - 1 ))}"
      fi
    '')

    # tmux: floating fzf picker to jump to any window/pane (tcmux-like)
    (writeShellScriptBin "tmux-jump" ''
      ${pkgs.tmux}/bin/tmux list-panes -a -F \
        '#{session_name}:#{window_index}.#{pane_index} [#{window_name}] #{pane_current_command} #{pane_current_path}	#{pane_id}' \
      | ${pkgs.fzf}/bin/fzf \
          --reverse \
          --with-nth=1 \
          --delimiter='\t' \
          --prompt='jump > ' \
          --preview='${pkgs.tmux}/bin/tmux capture-pane -ep -t {2}' \
          --preview-window=right:60% \
      | {
          read -r line || exit 0
          pane=$(printf '%s' "$line" | cut -f2)
          ${pkgs.tmux}/bin/tmux switch-client -t "$pane"
          ${pkgs.tmux}/bin/tmux select-window -t "$pane"
          ${pkgs.tmux}/bin/tmux select-pane -t "$pane"
        }
    '')
  ];

  programs.bash = {
    enable = true;
    enableCompletion = true;

    shellAliases = {
      # System tool alternatives
      cat = "bat";
      du = "dust";
      df = "duf";
      la = "eza -la";
      ll = "eza -l";
      ls = "eza";
      less = "less -R";
      top = "btop";

      # Documentation/Help
      tldr = "tldr --color always";

      # Nix
      flake-update = "nix flake update";

      # Emacs
      e = "emacs";

      # Git aliases
      g = "git";
      ga = "git add";
      gap = "git add -p";
      gb = "git branch";
      gba = "git branch -a";
      gbd = "git branch -d";
      gbm = "git branch -m";
      gc = "git commit";
      gca = "git commit --amend";
      gcm = "git commit --message";
      gcma = ''
        git commit -m "$(claude -p --no-session-persistence "Analyze the staged changes below and generate a commit message.
        Requirements:
        - Exactly ONE line, max 60 characters
        - Imperative mood (Add/Update/Fix/Remove/Refactor/Rename)
        - ASCII only, no quotes, no code blocks, no emojis, no trailing period
        - Output ONLY the commit message itself, nothing else
        - Do NOT include any prefixes, suffixes, explanations, or conversation markers

        Stat:
        $(git diff --cached --stat --no-color)

        Diff:
        $(git diff --cached --unified=0 --no-color | head -c 8000)")"
      '';
      gcl = "git clone";
      gco = "git checkout";
      gd = "git diff";
      gdc = "git diff --cached";
      gf = "git fetch";
      gg = "git grep";
      gl = "git log";
      gl1 = "git log --oneline";
      gm = "git merge";
      gp = "git push";
      gpl = "git pull";
      gpr = ''
        gh pr create --draft \
        --title "$(claude -p --no-session-persistence "以下の差分を読み、簡潔なPRタイトルをConventional Commits形式（<type>[optional scope]: <description>）で1行だけ生成してください。descriptionは小文字始まりで50文字以内の英語で、常体、Markdown装飾なし。余計な説明は不要。利用可能なtypeとscopeは .github/workflows/pr-title-lint.yml を参照してください。\n\n$(git diff origin/main...HEAD --no-color)")" \
        --body "$(claude -p --no-session-persistence "以下のPRテンプレートと差分を元に、PRの本文を日本語のMarkdown形式で作成してください。Markdownのコードブロック枠（\`\`\`）や挨拶は含めず、本文のみを出力してください。\n\nTemplate:\n$(cat "$(git rev-parse --show-toplevel)/.github/pull_request_template.md" 2>/dev/null || echo "")\n\nDiff:\n$(git diff origin/main...HEAD --no-color)")"
      '';
      gr = "git reset";
      gs = "git status";
      gswa = ''
        git switch -c "$(claude -p --no-session-persistence "Analyze the staged changes below and generate a Git branch name.\
        Requirements:\
        - Format: <type>/<short-description>\
        - Types: feat, fix, refactor, docs, chore, test, style, perf, ci, build\
        - Description: lowercase, hyphen-separated, max 40 characters\
        - ASCII only, no quotes, no code blocks, no trailing slash\
        - Output ONLY the branch name itself, nothing else\
        - Examples: feat/add-user-auth, fix/null-pointer-exception, refactor/simplify-config\
        \
        Files changed:\
        $(git diff --cached --stat --no-color)\
        \
        Detailed changes:\
        $(git diff --cached --unified=5 --no-color)" | tr -d '\n\r' | sed 's/^[[:space:]]*//;s/[[:space:]]*$//')"
      '';
      gtag = "git tag";

      # ghq
      gcd = "dir=$(ghq list -p | fzf) && [ -n \"$dir\" ] && cd \"$dir\"";

      # stern
      stern = "kubectl stern";

      # kubectl
      k = "kubectl";
      kc = "kubectl config";
      kcx = "kubectl config use-context";
      kcxn = "kubectl config set-context --current --namespace";
      kn = "kubens";
      kx = "kubectx";

      # k9s with TERM fix for tmux (https://github.com/derailed/k9s/issues/3722)
      k9s = "TERM=xterm-256color k9s";
    };

    profileExtra = ''
      # Add ~/.local/bin to PATH
      if [ -d "$HOME/.local/bin" ]; then
        export PATH="$HOME/.local/bin:$PATH"
      fi

      # Set Emacs as default editor
      export EDITOR="emacs"
      export VISUAL="emacs"

      # Enable color output for less
      export LESS="-R"

      # Pass the gh token to Nix to avoid GitHub rate limits. Not exported as
      # GITHUB_TOKEN, which would shadow gh's stored credentials and block
      # `gh auth login` / `gh auth refresh`.
      if command -v gh &> /dev/null; then
        _gh_token=$(gh auth token 2>/dev/null)
        if [ -n "$_gh_token" ]; then
          export NIX_CONFIG="access-tokens = github.com=$_gh_token"
        fi
        unset _gh_token
      fi

      # npm global prefix (Nix's nodejs is read-only)
      export NPM_CONFIG_PREFIX="$HOME/.npm-global"
      export PATH="$HOME/.npm-global/bin:$PATH"

      # Auto-install Claude Code via native installer if not present
      if [ ! -x "$HOME/.local/bin/claude" ]; then
        curl -fsSL https://claude.ai/install.sh | bash
      fi

      # Load SSH keys from macOS Keychain into ssh-agent (for SSH commit signing)
      ssh-add --apple-load-keychain 2>/dev/null || true
    '';

    initExtra = ''
      # gsw function: git switch with fzf when no argument provided
      gsw() {
        if [ $# -eq 0 ]; then
          branch=$(git branch --all --sort=-committerdate | grep -v HEAD | sed 's/.* //' | sed 's#remotes/origin/##' | awk '!seen[$0]++' | fzf)
          [ -n "$branch" ] && git switch "$branch"
        else
          git switch "$@"
        fi
      }

      # Load git completion script
      if [ -f ${pkgs.git}/share/bash-completion/completions/git ]; then
        source ${pkgs.git}/share/bash-completion/completions/git
      fi

      # Git prompt configuration
      export GIT_PS1_SHOWDIRTYSTATE=true
      export GIT_PS1_SHOWUNTRACKEDFILES=true
      export GIT_PS1_SHOWSTASHSTATE=true
      export GIT_PS1_SHOWUPSTREAM=auto

      # Git completion for aliases
      if type __git_complete &>/dev/null; then
        __git_complete g __git_main
        __git_complete ga _git_add
        __git_complete gap _git_add
        __git_complete gb _git_branch
        __git_complete gba _git_branch
        __git_complete gbd _git_branch
        __git_complete gbm _git_branch
        __git_complete gc _git_commit
        __git_complete gca _git_commit
        __git_complete gcm _git_commit
        __git_complete gcma _git_commit
        __git_complete gcl _git_clone
        __git_complete gco _git_checkout
        __git_complete gd _git_diff
        __git_complete gdc _git_diff
        __git_complete gf _git_fetch
        __git_complete gg _git_grep
        __git_complete gl _git_log
        __git_complete gl1 _git_log
        __git_complete gm _git_merge
        __git_complete gp _git_push
        __git_complete gpl _git_pull
        __git_complete gr _git_reset
        __git_complete gs _git_status
        __git_complete gsw _git_switch
        __git_complete gtag _git_tag
      fi

      # kubectl completion for alias
      if command -v kubectl &> /dev/null; then
        source <(kubectl completion bash)
        complete -F __start_kubectl k
      fi

      # kubectx/kubens completion for aliases
      if command -v kubectx &> /dev/null && [ -f ${pkgs.kubectx}/share/bash-completion/completions/kubectx ]; then
        source ${pkgs.kubectx}/share/bash-completion/completions/kubectx
        complete -F _kube_contexts kx
      fi
      if command -v kubens &> /dev/null && [ -f ${pkgs.kubectx}/share/bash-completion/completions/kubens ]; then
        source ${pkgs.kubectx}/share/bash-completion/completions/kubens
        complete -F _kube_namespaces kn
      fi

      # worktrunk shell integration & completions
      if command -v wt >/dev/null 2>&1; then eval "$(command wt config shell init bash)"; fi

      # mise setup
      if command -v mise &> /dev/null; then
        eval "$(mise activate bash)"
      fi

      # Krew setup
      if command -v krew &> /dev/null; then
        export PATH="${userHome}/.krew/bin:$PATH"

        # Install krew plugins if not already installed
        if [ ! -f "${userHome}/.krew/bin/kubectl-ctx" ]; then
          kubectl krew install ctx 2>/dev/null || true
        fi
        if [ ! -f "${userHome}/.krew/bin/kubectl-ns" ]; then
          kubectl krew install ns 2>/dev/null || true
        fi
      fi
    '';
  };

  # 無変換 is remapped to F13 by kanata (see windows/kanata.kbd). Inside a
  # terminal the Windows IME never sees it, so the raw F13 escape sequence
  # reaches readline, which consumes the prefix and self-inserts the final byte
  # ("R" in dev containers, "~" under WSL). Bind the full sequences to an empty
  # macro so the key does nothing instead.
  #
  # Kept in ~/.inputrc rather than bash's initExtra so it also covers other
  # readline consumers (python, psql, …) and travels as a single file.
  programs.readline = {
    enable = true;
    extraConfig = ''
      "\e[1;2R": ""
      "\e[25~": ""
    '';
  };

  xdg.configFile = {
    "nix/nix.conf".text = ''
      experimental-features = nix-command flakes
    '';
    "git/allowed_signers".text = ''
      takuya.a@gmail.com ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHUUYK9l21+ujAg7PUQ//XNSVeN9xJ255HkBIyfWkBw4
      takuya.asano@legalontech.jp ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIHUUYK9l21+ujAg7PUQ//XNSVeN9xJ255HkBIyfWkBw4
    '';
  };

  # Agent Skills — an open, vendor-neutral standard (https://agentskills.io),
  # adopted by Claude Code, Codex, Cursor, Gemini CLI, opencode, and others.
  # The canonical, tool-agnostic skills live under skills/<name>/SKILL.md in
  # this repo. Each agent discovers skills from its OWN path, so we symlink the
  # same source into each tool's directory. Today only Claude Code
  # (~/.claude/skills/); to wire up another agent, add a line pointing its
  # discovery path at the same ./skills/<name> source (e.g. .codex/skills/...).
  # To add a skill, drop a directory under skills/ and add a line here, then
  # run `rebuild`.
  home.file.".claude/skills/japanese-tech-writing".source =
    ./skills/japanese-tech-writing;

  # Upstream Agent Skills pulled from the `agent-skills` flake input
  # (anthropics/skills, Apache-2.0), pinned in flake.lock and updated via
  # `update`. Referenced from the Nix store — nothing is vendored into this
  # repo, so nothing is redistributed. To add one, symlink another
  # skills/<name> subdir of the input here.
  home.file.".claude/skills/skill-creator".source =
    "${agent-skills}/skills/skill-creator";
  home.file.".claude/skills/mcp-builder".source =
    "${agent-skills}/skills/mcp-builder";

  # Matt Pocock's grill-me (MIT), from the `mattpocock-skills` flake input.
  # grill-me is the manual /grill-me entry point; it delegates to grilling,
  # which holds the actual Socratic-interview methodology and auto-triggers on
  # "grill" phrases. Both are needed for the full behavior.
  home.file.".claude/skills/grill-me".source =
    "${mattpocock-skills}/skills/productivity/grill-me";
  home.file.".claude/skills/grilling".source =
    "${mattpocock-skills}/skills/productivity/grilling";

  # Claude global CLAUDE.md (shared across macOS/Linux)
  home.file.".claude/CLAUDE.md".text = ''
    # Global Claude Code Settings

    ~/.claude/settings.json, ~/.claude/notify.sh, and ~/.claude/keybindings.json
    are managed by Nix (Home Manager). notify.sh and keybindings.json are
    read-only symlinks and must not be edited directly.

    settings.json is a writable file that `rebuild` merges the Nix-declared
    settings into: declared keys are reset to their declared values on every
    rebuild (arrays are replaced wholesale), undeclared keys such as `model`
    are kept. Do not edit it by hand to change a declared key -- the edit is
    lost on the next rebuild.

    To change settings:
    1. Edit ~/ghq/github.com/takuyaa/dotfiles/home-common.nix
       (or home-darwin.nix / home-linux.nix for OS-specific settings)
    2. Run `rebuild`

    Private instructions should be placed in ~/.claude/CLAUDE.local.md (not managed by Nix).

    ## Memory management policy

    Prefer improving the project harness over saving local memory.
    When you learn something durable, decide where it belongs:

    - **Belongs to the project** (build/test commands, architecture,
      conventions, gotchas, recurring tasks) -> edit that project's
      `CLAUDE.md` or files under its `.claude/`. This is portable across
      machines, shareable, and reviewable -- always prefer it.
    - **Belongs to me / cross-project preference** that should not live in a
      shared repo -> this global `~/.claude/CLAUDE.md` or local memory.
    - Use local memory only for facts that are machine/checkout-specific or
      must not be committed. Treat it as a last resort, not the default.

    Before saving a memory, ask: "Could this be a one-line improvement to the
    project's CLAUDE.md instead?" If yes, do that.

    ## Pull requests and commits

    - Do not include the Claude Code session URL (`https://claude.ai/code/session_...`)
      in PR descriptions or commit messages.
    - Write PR descriptions so they stand on their own. Do not mention the
      working context they came from (e.g. "split out from branch X",
      "for chapter Y").
    - When splitting changes into PRs, make one PR per item the user listed,
      not a single combined PR.

    ## Bash sandbox

    Under the working directory, the sandbox denies writes to `.git/config`
    and `.git/hooks/*` at any depth, including inside repositories you just
    created. `$TMPDIR` and other writable paths are not affected.

    - Only `git push`, `git branch`, `git clone`, and `git init` run outside
      the sandbox, and only as a standalone command: no `cd ... &&` prefix,
      no `&&` chain, no pipe. A chained or piped form stays sandboxed, where
      push cannot record the upstream (it still reaches the remote).
    - `git clone` and `git init` leave the sandbox only with a relative
      destination (or none). An absolute, `~`, or `..` destination stays
      sandboxed and fails, so cloning outside the working directory (e.g.
      into the ghq root) needs the user to run `! git clone ...`.
    - A repository created under the working directory cannot be removed
      afterwards: `rm -rf` leaves `.git/config` and `.git/hooks/*` behind.
      Put throwaway repositories under `$TMPDIR` instead; otherwise ask the
      user to run `! rm -rf <dir>`.
  '';

  # ~/.claude/settings.json は Nix ストアへのシンボリックリンクにせず、
  # activation のたびにここの宣言を書き込み可能な実ファイルへマージする
  # （mutableSettings）。`/model` のように Claude Code 自身が書き戻す設定を
  # 手元で保存できるようにするため。マージの規則:
  # - ここで宣言したキーは rebuild のたびに宣言値へ戻る。配列
  #   （permissions.allow など）は丸ごと置き換わるので、手元で足した
  #   許可は残らない。
  # - 宣言していないキー（model など）はファイル側の値が残る。手元で
  #   切り替えたい設定は、ここに書かないことで可変になる。
  # - 宣言を消してもファイルからは消えない。消すときは手で削除する。
  programs.claude-code = {
    enable = true;
    # CLI はネイティブインストーラで入れている（profileExtra 参照）。
    package = null;
    mutableSettings = true;
    settings = {
      effortLevel = "high";
      alwaysThinkingEnabled = true;
      # Use the fullscreen (alt-screen) renderer regardless of how the shell
      # was launched. Equivalent to /tui fullscreen; unlike CLAUDE_CODE_NO_FLICKER
      # (set in profileExtra, login-shell only) this does not depend on .profile
      # being sourced, so code-server terminals / non-login shells get it too.
      tui = "fullscreen";
      enabledMcpjsonServers = ["linear-server"];
      enableAllProjectMcpServers = true;
      # プラグインは宣言的に有効化する。`claude plugin ...` や `/plugin` で
      # 入れたものは settings.json に残るが、宣言には載らないので他のホスト
      # へは伝わらない。常用するものはここに書く。
      # マーケットプレースの実体は起動時に ~/.claude/plugins/ 以下へ
      # クローンされる。
      extraKnownMarketplaces = {
        worktrunk.source = {
          source = "github";
          repo = "max-sixty/worktrunk";
        };
      };
      # キーは "<plugin-id>@<marketplace-id>"。
      enabledPlugins = {
        "worktrunk@worktrunk" = true;
      };
      env = {
        ENABLE_TOOL_SEARCH = "true";
        # セッション終了前後に出る「How is Claude doing this session?」の
        # アンケートを出さない。
        CLAUDE_CODE_DISABLE_FEEDBACK_SURVEY = "1";
        # 実体の settings.json に手で入っていた値を宣言側に取り込んだもの。
        # 自動コンパクト前に使うコンテキスト幅（トークン）。
        CLAUDE_CODE_AUTO_COMPACT_WINDOW = "300000";
        # Determinate Nix は sentry-native 経由で毎回 crashpad_handler を起動する。
        # Seatbelt が Mach サービス登録を拒むため、サンドボックス内で nix を叩く
        # たびに bootstrap_check_in の ERROR/FATAL が出る（動作自体は無害）。
        # 空にするとレポータを起動しなくなる。nix.conf の設定では効かず、
        # 環境変数のみが効く。素のターミナル側の挙動はここでは変えない。
        NIX_SENTRY_ENDPOINT = "";
      };
      hooks = {
        PreToolUse = [{
          matcher = "AskUserQuestion";
          hooks = [{
            type = "command";
            command = "echo '{\"cwd\": \"'\"$(pwd)\"'\", \"notification_type\": \"idle_prompt\"}' | ~/.claude/notify.sh";
          }];
        } {
          # Block `git push --force` / `-f`; `--force-with-lease` and
          # `--force-if-includes` stay allowed since they check the remote
          # ref before overwriting.
          matcher = "Bash";
          hooks = [{
            type = "command";
            command = ''jq -r '.tool_input.command // empty' | { cmd=$(cat); if printf '%s' "$cmd" | grep -Eq '\bgit[[:space:]]+push\b' && printf '%s' "$cmd" | grep -Eq -- '(^|[[:space:]])(--force|-f)([[:space:]]|$)'; then echo '{"hookSpecificOutput":{"hookEventName":"PreToolUse","permissionDecision":"deny","permissionDecisionReason":"git push --force / -f はハーネスでブロックされています。安全な --force-with-lease を使うか、必要な場合は手動のターミナルで実行してください。"}}'; fi; }'';
          }];
        }];
        Stop = [{
          matcher = "";
          hooks = [{
            type = "command";
            command = "echo '{\"cwd\": \"'\"$(pwd)\"'\", \"notification_type\": \"stop\"}' | ~/.claude/notify.sh";
          }];
        }];
        Notification = [{
          matcher = "permission_prompt";
          hooks = [{
            type = "command";
            command = "echo '{\"cwd\": \"'\"$(pwd)\"'\", \"notification_type\": \"permission_prompt\"}' | ~/.claude/notify.sh";
          }];
        }];
      };
      permissions = {
        defaultMode = "auto";
        allow = [
          "Bash(basename:*)"
          "Bash(cal:*)"
          "Bash(cat:*)"
          "Bash(cut:*)"
          "Bash(date:*)"
          "Bash(darwin-rebuild list-generations:*)"
          "Bash(diff:*)"
          "Bash(dirname:*)"
          "Bash(du:*)"
          "Bash(file:*)"
          "Bash(gh run view:*)"
          "Bash(git add:*)"
          "Bash(git blame:*)"
          "Bash(git diff:*)"
          "Bash(git fetch:*)"
          "Bash(git log:*)"
          "Bash(git ls-files:*)"
          "Bash(git ls-remote:*)"
          "Bash(git ls-tree:*)"
          "Bash(git pull:*)"
          "Bash(git remote:*)"
          "Bash(git rev-parse:*)"
          "Bash(git shortlog:*)"
          "Bash(git show:*)"
          "Bash(git status:*)"
          "Bash(git worktree:*)"
          "Bash(gpgconf --list-options gpg-agent)"
          "Bash(grep:*)"
          "Bash(head:*)"
          "Bash(jq:*)"
          "Bash(ls:*)"
          "Bash(mkdir:*)"
          "Bash(nix derivation show:*)"
          "Bash(nix flake info:*)"
          "Bash(nix flake metadata:*)"
          "Bash(nix flake show:*)"
          "Bash(nix hash:*)"
          "Bash(nix log:*)"
          "Bash(nix path-info:*)"
          "Bash(nix registry list:*)"
          "Bash(nix search:*)"
          "Bash(nix show-config:*)"
          "Bash(nix store ls:*)"
          "Bash(nix why-depends:*)"
          "Bash(pwd:*)"
          "Bash(realpath:*)"
          "Bash(sort:*)"
          "Bash(stat:*)"
          "Bash(tail:*)"
          "Bash(terraform init:*)"
          "Bash(terraform plan:*)"
          "Bash(touch:*)"
          "Bash(tr:*)"
          "Bash(tree:*)"
          "Bash(uniq:*)"
          "Bash(wc:*)"
          "Bash(which:*)"
          "WebFetch(domain:code.claude.com)"
          "WebFetch(domain:docs.anthropic.com)"
          "WebFetch(domain:docs.claude.com)"
          "WebFetch(domain:docs.docker.com)"
          "WebFetch(domain:github.com)"
          "WebFetch(domain:raw.githubusercontent.com)"
          "WebFetch(domain:registry.terraform.io)"
          "WebSearch"
          "mcp__linear-server__get_document"
          "mcp__linear-server__get_issue"
          "mcp__linear-server__get_issue_status"
          "mcp__linear-server__get_project"
          "mcp__linear-server__get_team"
          "mcp__linear-server__get_user"
          "mcp__linear-server__list_comments"
          "mcp__linear-server__list_cycles"
          "mcp__linear-server__list_documents"
          "mcp__linear-server__list_issue_labels"
          "mcp__linear-server__list_issue_statuses"
          "mcp__linear-server__list_issues"
          "mcp__linear-server__list_project_labels"
          "mcp__linear-server__list_projects"
          "mcp__linear-server__list_teams"
          "mcp__linear-server__list_users"
          "mcp__linear-server__search_documentation"
          "mcp__notion__notion-fetch"
          "mcp__notion__notion-get-comments"
          "mcp__notion__notion-get-self"
          "mcp__notion__notion-get-teams"
          "mcp__notion__notion-get-user"
          "mcp__notion__notion-get-users"
          "mcp__notion__notion-query-data-sources"
          "mcp__notion__notion-search"
        ];
        deny = [];
        ask = [];
      };
      language = "japanese";
      sandbox = {
        # macOS は Seatbelt、Linux は bubblewrap + socat（home-linux.nix）。
        # k8s の dev pod は rootless Docker 対応（AppArmor Unconfined、/proc と
        # /sys のマスク解除）で bwrap が動くようになったので、両 OS で有効。
        enabled = true;
        # bwrap や socat が無い・動かない環境で黙って非サンドボックスに落ちる
        # のを防ぐ。代わりに Bash が「Sandbox is required but failed to
        # initialize」で全滅するので、そのときはリポジトリの
        # .claude/settings.local.json に sandbox.enabled=false を書いて切り戻す
        # （こちらはホットリロードされる）。
        failIfUnavailable = true;
        # strict: 失敗時の非サンドボックス再実行（dangerouslyDisableSandbox）を
        # 閉じる。excludedCommands は strict でも効く。ただしユーザー設定
        # （このファイル）に書いたものだけで、strict 中はプロジェクトの
        # .claude/settings.json / settings.local.json の entry は捨てられる。
        # 以前 "scp の除外が効かない" と見えたのは書式の誤り: entry は
        # 許可ルールの括弧の中身（"git push *"）であって "Bash(scp:*)" の形
        # ではない（2.1.322 のメッセージ "list the whole command, or its start
        # followed by ` *`, in sandbox.excludedCommands" で確認）。
        allowUnsandboxedCommands = false;
        # サンドボックスの外で動かすコマンド。外に出しても通常の許可フロー
        # （auto モードなら分類器）は通る。コマンド列の全部が一致したときだけ
        # 外に出るので `git add && git push` のような連結や cd 付きは中のまま。
        #
        # .git/config を書く git 操作を外に出す。サンドボックスは
        # .git/config.lock に /dev/null をマウントして書き込みを禁じ、
        # "could not lock config file" になる。switch -c/checkout -b は
        # branch.autoSetupMerge = false で回避済み。残っていたのが
        # - 初回 push: push.autoSetupRemote の upstream 記録（push 自体は通る）
        # - branch -u / --set-upstream-to（失敗）、branch -m/-c（名前は変わるが
        #   rc=128 で古い branch.* 設定が残る）、branch -d/-D（警告のみ）
        # で、upstream は毎回 `! git branch -u …` で人が打っていた。
        # git branch はローカル参照の操作だけでネットワークにも cwd の外にも
        # 触れないので丸ごと外に出す。git config は core.hooksPath などを
        # 書けるので外に出さない（.git/config が守られている本来の理由）。
        #
        # git clone / git init も同じ保護に当たる。cwd 配下では新しく作る
        # サブディレクトリの .git/hooks と .git/config まで書き込み禁止で、
        # init は hooks テンプレートのコピーで "Operation not permitted"、
        # `--template=` を付けても "could not lock config file" になる。
        # なので外に出す。外では接続先の制限も外れる（clone は allowedDomains
        # 以外のホストにも届く）。
        # - 外に出るのは宛先が相対パスのときだけ。絶対パス、`~`、`..` を含む
        #   宛先は entry に一致しても中のまま（実機で確認）で、cwd の外
        #   （ghq のルートなど）への clone は今も書き込み禁止で落ちる。
        # - "git init *" は引数なしの `git init` にも一致する。
        # - 外に出るのは clone / init だけ。cwd 配下に作ったリポジトリへの
        #   その後の操作は中なので、.git/config を書く操作も `rm -rf` も
        #   失敗する（.git/config と .git/hooks/* が消せずに残る）。
        #   この保護は cwd 配下だけで、$TMPDIR や allowWrite で開けたパスには
        #   掛からない。使い捨てのリポジトリは $TMPDIR 配下に作る。
        #
        # ssh は外に出さず、サンドボックスの中から proxy 経由で通す
        # （network.allowedDomains の homelab の項を参照）。素の `ssh host` は
        # 中では動かない: proxy 変数を無視して直接つなごうとし（Linux は netns
        # 分離で "Network is unreachable"）、/nix/store が nobody 所有に見える
        # ので ~/.ssh/config も "Bad owner or permissions" で拒否される。
        # サンドボックスが git 用に用意する $GIT_SSH_COMMAND（socat で proxy に
        # CONNECT する ProxyCommand 付き）に `-F /dev/null` と IP・ユーザー・鍵を
        # 明示して使う:
        #   eval "$GIT_SSH_COMMAND -F /dev/null -i ~/.ssh/id_ed25519 takuya-a@100.120.98.107 hostname"
        #
        # scp、kubectl（port-forward/exec が localhost 分離と衝突）、
        # ansible-playbook（ssh 経由）は今も `! <command>` で人が実行する。
        # 外に出すなら同じ書式でここに足す。
        excludedCommands = [
          "git push *"
          "git branch *"
          "git clone *"
          "git init *"
        ];
        # macOS 専用。Go 製 CLI（gh, gcloud, terraform）の TLS 検証を proxy 下で
        # 通す。Linux では無視される。
        enableWeakerNetworkIsolation = true;
        # サンドボックスの書き込み許可はカレントディレクトリと $TMPDIR だけなので、
        # 共有キャッシュをホームに持つパッケージマネージャはここで個別に開ける。
        # 開けないと uv は "Operation not permitted" で落ち、pnpm はグローバル
        # ストアを諦めてリポジトリ内に .pnpm-store を作ってしまう。
        filesystem = {
          # サンドボックスは既定でクラウドや SSH の認証情報を隠す。そのうち
          # terraform が GCS の state と Secret Manager を読むのに使う gcloud の
          # ADC だけを見せる。ディレクトリ全体（~/.config/gcloud）は開けない:
          # gcloud CLI 自身の認証情報（credentials.db）は隠したままにする。
          # これでサンドボックス内のコマンドは ADC の持ち主の権限で GCP を
          # 操作できる。
          allowRead = [
            "~/.config/gcloud/application_default_credentials.json"
          ];
          allowWrite = [
            "~/.cache/uv"           # uv: wheel / パッケージキャッシュ
            "~/.local/share/uv"     # uv python install, uv tool install
            "~/Library/pnpm"        # pnpm (macOS): content-addressable store, global bin
            "~/Library/Caches/pnpm" # pnpm (macOS): メタデータキャッシュ
            "~/.local/share/pnpm"   # pnpm (Linux): 同上
            "~/.cache/pnpm"         # pnpm (Linux): 同上
            "~/.npm"                # npm/npx: _cacache（difit や playwright ラッパーが使う）
            "~/.npm-global"         # npm -g の prefix（NPM_CONFIG_PREFIX）
            "~/.bun"                # bun: install キャッシュとグローバル bin
            "~/.cache/nix"          # nix flake check / nix eval の fetcher lock と eval キャッシュ
            "~/.docker"             # docker: buildx の builder 状態と CLI が更新する config.json / contexts
          ];
        };
        network = {
          # Linux では rootless Docker の socket（$XDG_RUNTIME_DIR/docker.sock）
          # への経路でもある。daemon は自分のものなので、docs が警告する
          # 「docker.sock = ホスト全権」ほどの重みはない。
          allowAllUnixSockets = true;
          # ローカルポートへの bind 許可。無効だと dev server も difit も
          # 起動できないうえ、失敗が sandbox_violations ではなく素の
          # "Operation not permitted" として出るので、アプリ側のバグと
          # 誤診しやすい。追加で開く通信路は allowAllUnixSockets と同種で、
          # 増分リスクは小さいと判断した。macOS 専用の設定。
          allowLocalBinding = true;
          # サンドボックスから許可プロンプトなしで到達できるホスト。
          # 未指定のホストは従来どおり都度プロンプトになる
          # （strictAllowlist は立てていないので、ここは deny リストでは
          # なく「聞かずに通す」ホストの列挙）。一度 deny を選ぶと
          # そのセッション中は拒否が残り続けるので、繰り返し叩く
          # API はここに書いておく。
          allowedDomains = [
            "api.openai.com"
            # 毎セッション叩く開発インフラ。github.com は持ち出し経路にも
            # なり得る広い許可だが、git push / gh / flake input の取得で
            # どのみち常時使うので、都度聞かれる意味が薄い。
            "github.com"
            "api.github.com"
            "*.githubusercontent.com"
            # docker build が Docker Hub のイメージを引くときの認証トークン取得。
            # トークンは docker CLI（サンドボックスの中）が取りに行く。レイヤー
            # 本体は外で動く rootless daemon が直接引くので、ここに要るのは
            # この 1 つだけ。
            "auth.docker.io"
            "cache.nixos.org"
            "registry.npmjs.org"
            "pypi.org"
            "files.pythonhosted.org"
            # rustup: チャンネルのマニフェストとツールチェーン本体の配布元。
            # 無いと `rustup toolchain install` が "tunnel error" で落ちる。
            "static.rust-lang.org"
            # homelab の各マシン。proxy は IP 宛ての CONNECT も同じリストで
            # 判定する（プライベートアドレスも tailnet の 100.x も通る）。
            # ssh の通し方は excludedCommands のコメントを参照。
            "10.0.10.64"     # alpha (Proxmox ホスト)
            "10.0.10.68"     # echo (k3s-agent-01)
            "10.0.10.69"     # foxtrot (k3s-agent-02)
            "10.0.10.128"    # k3s-server-01
            "10.0.10.129"    # k3s-server-02
            "10.0.10.130"    # k3s-server-03
            "100.120.98.107" # dev pod (Tailscale)
          ];
        };
      };
      # worktrunk のステータスライン。ディレクトリ・ブランチ・作業ツリーの
      # 汚れ具合・diff 行数・モデル名・コンテキスト残量・レート制限のペース
      # 通知を 1 行で出す（`wt list` と同じセルを使う）。CI の取得で 1〜2 秒
      # かかることがあるが、Claude Code はこれをバックグラウンドで動かすので
      # 入力はブロックされない。自作の statusline-command.sh を置き換えた。
      # `wt config plugins claude install-statusline` が書く内容と同じものを
      # 宣言している。
      statusLine = {
        type = "command";
        command = "wt list statusline --format=claude-code";
      };
    };
  };

  # Custom keybindings on top of Claude Code's defaults (only the overrides,
  # not a full copy of the defaults -- user bindings are additive, so listing
  # everything here would go stale whenever upstream changes its defaults).
  # Transcript mode's line-scroll (Ctrl+n/Ctrl+p) is already emacs-style by
  # default; these add emacs-style page-scroll (Ctrl+v / Alt+v) alongside the
  # existing vi-style keys (j/k, Ctrl+b/Ctrl+f, space, b).
  # Ctrl+v never reaches Claude Code under Windows Terminal: WT binds it to
  # paste, and kanata's 無変換+v (= Right Ctrl+v) relies on that binding, so it
  # stays. Page down with space / Ctrl+f there instead.
  home.file.".claude/keybindings.json" = {
    text = builtins.toJSON {
      "$schema" = "https://www.schemastore.org/claude-code-keybindings.json";
      "$docs" = "https://code.claude.com/docs/en/keybindings";
      bindings = [
        {
          context = "Transcript";
          bindings = {
            "ctrl+v" = "scroll:fullPageDown";
            "alt+v" = "scroll:fullPageUp";
          };
        }
      ];
    };
  };

  programs.home-manager.enable = true;

  programs.direnv = {
    enable = true;
    enableBashIntegration = true;
    nix-direnv.enable = true;
  };

  programs.emacs = {
    enable = true;
    package = pkgs.emacs-nox;
  };

  programs.fzf = {
    enable = true;
    enableBashIntegration = true;
  };

  programs.git = {
    enable = true;
    signing = {
      format = "ssh";
      key = "${userHome}/.ssh/id_ed25519.pub";
      signByDefault = true;
    };
    ignores = [
      # macOS
      ".DS_Store"

      # Claude
      "**/.claude/settings.local.json"
      "CLAUDE.local.md"

      # Serena MCP
      ".serena/"

      # Playwright MCP
      ".playwright-mcp/"
    ];
    includes = [
      { path = "~/.config/git/config.local"; }
    ];
    settings = {
      user = {
        name = "Takuya Asano";
        email = "takuya.a@gmail.com";
      };
      init.defaultBranch = "main";
      push.autoSetupRemote = true;
      # `git switch -c X origin/main` などで origin/main を upstream にしない。
      # upstream は初回 push で autoSetupRemote が同名ブランチに張る（origin/main
      # 追跡のままだと push.default=simple がブランチ名不一致で push を拒否する）。
      # Claude のサンドボックスは .git/config への書き込みを禁じるので、
      # ブランチ作成のたびに "could not lock config file" で落ちるのも防げる。
      branch.autoSetupMerge = false;
      pull.ff = "only";
      core.editor = "emacs";
      gpg.ssh.allowedSignersFile = "${userHome}/.config/git/allowed_signers";
      credential."https://github.com".helper = "${pkgs.gh}/bin/gh auth git-credential";
    };
  };

  programs.ssh = {
    enable = true;
    enableDefaultConfig = false;
    settings."*" = {
      AddKeysToAgent = "yes";
      # UseKeychain is macOS-only; set in home-darwin.nix (it errors out on Linux's OpenSSH)
      SendEnv = "LANG LC_*";
      Ciphers = "+aes256-cbc";
      VisualHostKey = "yes";
    };
  };

  programs.starship = {
    enable = true;
    enableBashIntegration = true;
    settings = {
      command_timeout = 1000;  # Increase from 500ms default to avoid timeout warnings
    };
  };

  programs.tmux = {
    enable = true;
    baseIndex = 1;
    escapeTime = 0;
    historyLimit = 50000;
    keyMode = "emacs";
    mouse = true;
    prefix = "C-t";
    terminal = "tmux-256color";

    # セッション構成の保存・復元。tmux server は起動時のバイナリを掴み続けるので、
    # tmux 自体を更新するにも server のメモリを解放するにも kill-server が要る。
    # そのとき窓割り・ペイン・作業ディレクトリを失わないための保険。
    #
    # 保存: C-t C-s / 復元: C-t C-r (continuum が 15 分ごとに自動保存もする)
    # 自動復元 (@continuum-restore) は入れていない。tmux を起動しただけで
    # 各ペインの claude が勝手に立ち上がると事故になるため、復元は明示操作にする。
    plugins = with pkgs.tmuxPlugins; [
      {
        plugin = resurrect;
        extraConfig = ''
          set -g @resurrect-capture-pane-contents 'on'

          # claude を復元対象にする。~ は「コマンド名を含む」前方一致で、
          # `claude -c` のように引数つきで動いているペインも拾う。
          # -> の右が復元時に実行するコマンド。素の `claude` だと新規会話に
          # なってしまうので --resume でその作業ディレクトリの会話を選ばせる。
          set -g @resurrect-processes '"~claude->claude --resume"'
        '';
      }
      {
        plugin = continuum;
        extraConfig = ''
          set -g @continuum-save-interval '15'
        '';
      }
    ];

    extraConfig = ''
      # Claude Code compatibility (https://code.claude.com/docs/en/terminal-config)
      # - allow-passthrough: let notifications/progress reach the outer terminal
      # - extended-keys: distinguish Shift+Enter from plain Enter
      set -g allow-passthrough on
      set -s extended-keys on
      set -as terminal-features 'xterm*:extkeys'

      # OSC 52 clipboard: relay copy events to the outer terminal's clipboard.
      # `set-clipboard on` makes tmux's own copy (mouse drag, copy-mode) emit
      # OSC 52, and also passes OSC 52 from inner apps (Claude TUI, nvim).
      # Pair with `terminal-features ...:clipboard` so tmux knows the outer
      # term accepts OSC 52 (Windows Terminal v1.20+, kitty, wezterm, iTerm2).
      # Lets us mouse-drag inside a single pane and paste on the Windows side,
      # without falling back to Shift+drag (which ignores pane boundaries).
      set -g set-clipboard on
      set -as terminal-features 'xterm*:clipboard'

      # Pane splitting keybindings
      bind | split-window -h -c "#{pane_current_path}"
      bind - split-window -v -c "#{pane_current_path}"

      # Floating picker: jump to any window/pane via fzf in a centered popup
      bind j display-popup -w 80% -h 70% -E "tmux-jump"

      # Auto-balance panes on split/close. The same rebalance logic
      # (${tmuxRebalanceLayout}) runs from each trigger below.
      #
      # NOTE: after-kill-pane does not fire in tmux (the pane/context is destroyed),
      # and pane-exited only fires when the pane's program exits (e.g. `exit`), NOT
      # on kill-pane. So the `x` binding has to call the rebalance explicitly.
      #
      # The rebalance MUST be a { } command block, not "kill-pane ; ...": inside
      # confirm-before a single quoted string only runs the first ; -separated
      # command (kill-pane), silently dropping the rebalance — so 4->3 kept tmux's
      # default lopsided split instead of the even-horizontal 3-way we want.
      set-hook -g after-split-window "${tmuxRebalanceLayout}"
      set-hook -g pane-exited        "${tmuxRebalanceLayout}"
      bind x confirm-before -p "kill-pane #P? (y/n)" {
        kill-pane
        ${tmuxRebalanceLayout}
      }

      # Cyclic pane navigation: next/prev pane (repeatable)
      bind -r C-n select-pane -t :.+
      bind -r C-p select-pane -t :.-

      # Directional pane navigation: tap arrows after C-t to move repeatedly
      # (bare arrows, so C-arrow keeps tmux's default 1-cell resize-pane)
      bind -r Up    select-pane -U
      bind -r Down  select-pane -D
      bind -r Left  select-pane -L
      bind -r Right select-pane -R

      # Give repeatable binds a bit more time for comfortable chained moves
      set -g repeat-time 600

      # Pane resizing
      bind -r M-Up resize-pane -U 5
      bind -r M-Down resize-pane -D 5
      bind -r M-Left resize-pane -L 5
      bind -r M-Right resize-pane -R 5

      # Open new window in current directory
      bind c new-window -c "#{pane_current_path}"

      # Status bar
      set -g status-position top
      set -g status-style "bg=default,fg=white"
      # このサーバがどのマシンで動いているかを status-left の先頭に色付きで出す。
      # %if はサーバが conf を読む時に一度だけ評価され、各サーバが自分の #h を見る。
      # ローカル tmux の中から dev しても、外側・内側の bar がそれぞれ正しく名乗る。
      # dev-0 はホスト名で判定する (StatefulSet の pod 名なので安定しており、
      # et / kubectl exec など経路に依らない)。mac / WSL のホスト名はこの repo に
      # 持たせず、「dev-0 でなく ssh でもない」をローカル扱いにする。
      # fg は black でなく colour16 (#000000): Windows Terminal など bold を「明るい色」に
      # 置き換える端末では ANSI の black (colour0) が bright black (灰) に化けるため。
      # 256 色指定はこの置き換えの対象外なので、bold のまま真っ黒で出る。
      %if "#{==:#{host_short},dev-0}"
        set -g @host_badge "#[bg=colour166,fg=colour16,bold] #h "   # dev-0: 橙
      %elif "#{!=:#{SSH_CONNECTION},}"
        set -g @host_badge "#[bg=colour136,fg=colour16,bold] #h "   # その他の remote: 黄
      %else
        set -g @host_badge "#[bg=colour64,fg=colour16,bold] #h "    # ローカル (mac / WSL): 緑
        set -g status-position bottom   # 入れ子時に dev-0 の上段 bar と重ねない
      %endif
      set -g status-left "#{E:@host_badge}#[default] #[fg=green][#S] "
      # 既定の 10 桁だとバッジだけでほぼ埋まり、[#S] が途中で切れる。
      set -g status-left-length 40

      # 先頭の #(continuum_save.sh) は continuum の自動保存フック。continuum は
      # タイマーではなくステータスバーの再描画で保存判定するので、これが
      # status-right に載っていないと 15 分ごとの保存が一度も走らない。
      # この extraConfig はプラグインの run-shell より後に評価されるため、
      # 素の `set -g status-right` だと continuum が差し込んだフックを
      # 上書きして消してしまう。順序に頼らず自分で書いておく。
      set -g status-right "#(${pkgs.tmuxPlugins.continuum}/share/tmux-plugins/continuum/scripts/continuum_save.sh)#[fg=cyan]%Y-%m-%d %H:%M"

      # Window status - show git branch or directory basename
      set -g window-status-format "#I:#(tmux-window-info '#{pane_current_path}')#F"
      set -g window-status-current-format "#I:#(tmux-window-info '#{pane_current_path}')#F"
      set -g window-status-current-style "fg=yellow,bold"

      # Pane styling - dim inactive panes to highlight active pane
      set -g window-style "fg=colour240,bg=terminal"
      set -g window-active-style "fg=terminal,bg=terminal"
      set -g pane-border-style "fg=colour238"
      set -g pane-active-border-style "fg=green"
      set -g pane-border-lines heavy
      set -g pane-border-indicators arrows
      set -g pane-border-status top
      set -g status-interval 5
      set -g pane-border-format " #[fg=colour240]#{pane_index} #{?pane_active,#[fg=green]●,#[fg=colour238]○} #[fg=colour240]#{pane_current_command} #[fg=magenta]#(tmux-pane-info '#{pane_current_path}' #{pane_width})#[default] "
    '';
  };

  programs.zoxide = {
    enable = true;
    enableBashIntegration = true;
  };
}
