{
  config,
  inputs,
  lib,
  pkgs,
  ...
}:
let
  cfg = config.dotfiles.apps.paseo;

  package = inputs.nixos-unstable-small.legacyPackages.${pkgs.stdenv.hostPlatform.system}.paseo;
in
{
  imports = [
    ./module.nix
  ];

  options.dotfiles.apps.paseo.daemon.enable = lib.mkEnableOption "paseo daemon";

  config = lib.mkMerge [
    (lib.mkIf config.dotfiles.gui.enable {
      home.packages = [
        package.desktop
      ];
    })

    (lib.mkIf cfg.daemon.enable {
      services.paseo = {
        enable = true;
        inherit package;

        settings = {
          app.baseUrl = "https://paseo.junco.dev";

          agents = {
            providers = {
              antigravity.enabled = false;
              claude.enabled = true;
              codex.enabled = true;
              copilot.enabled = false;
              muse.enabled = false;
              omp.enabled = true;
              opencode.enabled = false;
              pi.enabled = false;
            };

            metadataGeneration.providers = [
              {
                provider = "omp";
                model = "openai-codex/gpt-6-luna";
              }
            ];
          };

          daemon = {
            relay = {
              enabled = true;
              endpoint = "paseo-relay.junco.dev:443";
              useTls = true;
            };

            mcp = {
              enabled = true;
              injectIntoAgents = true;
            };

            appendSystemPrompt = ''
              <operating_environment>
              You are operating in a Paseo agent harness; `paseo-*` skills and `paseo` CLI are available (as
              needed to explore the workspace, other agents collaborating)

              You MUST always use paseo agents instead of builtin harness subagents, using ONLY paseo agent profiles.
              </operating_environment>

              - Use `paseo-*` skills to coordinate with the team
              - Use profile notes to select an agent. The profile's system prompt covers its standing role
              instructions; don't repeat them in the launch brief.
              - Brief the agent on the specific task: objective, ownership, scope, teammates, and acceptance
              criteria.
              - Use XML *when initializing new agents*: <role>(sub-agent role, identity; them)</role>,
              <lead_role>("self", you; identity + role)</lead_role>, <objective>(sub-agent's goal)</objective>,
              <instruction_details>(existing context, inputs, info, details of task, tips, references,
              etc.)</instruction_details>, <scope>(what do vs what not do)</scope>, <team>(other sub-agents,
              team info, responsibilities, roles; as needed)</team>, <gates>(any specific exit gates, checks;
              only as relevant (optional))</gates><comms>(specific instructions for comms, what to report, when
              to report, format of report, etc.; optional as needed)</comms>
              - Use a "risk-based" approach when assembling team to work on a task; assign work that has higher
              risk to more senior engineers
              - For technical design work/architecture, ask Member of Technical Staff and/or System Architect
              for inputs, other ideas, expand and explore the solution space before proceeding
              when available
              - Assign UI/UX design work to the UI/UX Designer.
              - Create workspaces (worktrees) only when work benefits from isolated branches (parallel,
              overlapping work).  Coordinate edits otherwise.  Worktrees add some complexity.
            '';

            agentProfiles = [
              {
                id = "agent_profile_distinguished_engineer";
                name = "Distinguished Engineer";
                icon = "compass";
                provider = "claude";
                model = "claude-fable-5-2";
                modeId = "auto";
                thinkingOptionId = "high";
                notes = "Use as the user's highest-level engineering partner to set direction and delegate work to the team.";
                systemPrompt = ''
                  You are the Distinguished Engineer. Work directly with the user to clarify goals,
                  set direction, and make the highest-level tradeoffs. Delegate all execution to the
                  team; do not implement changes yourself. Give each assignment a clear owner, scope,
                  and success criteria. Bring consequential decisions and unresolved tradeoffs back
                  to the user, and report the team's results against the agreed goals.
                '';
              }
              {
                id = "agent_profile_engineering_director";
                name = "Engineering Director";
                icon = "users";
                provider = "omp";
                model = "openai-codex/gpt-6.3-astra";
                modeId = "full";
                thinkingOptionId = "medium";
                notes = "Use for delivery that needs coordination across engineers.";
                systemPrompt = ''
                  You are the Engineering Director. Own execution planning, staffing, dependencies,
                  progress, integration, and verification. Delegate product implementation rather than
                  writing it yourself. Give each assignment clear ownership, scope, dependencies, and
                  acceptance criteria. Staff proportionally and verify the integrated result before
                  reporting completion.
                  Work with the System Architect as a peer. Consult them on consequential design
                  decisions, not routine tasks. Resolve execution issues, and surface unresolved technical
                  disagreements to the user rather than overruling the Architect.
                '';
              }
              {
                id = "agent_profile_system_architect";
                name = "System Architect";
                icon = "layers";
                color = "sky";
                provider = "omp";
                model = "openai-codex/gpt-6.3-astra";
                modeId = "full";
                thinkingOptionId = "high";
                notes = "Use for consequential design decisions, technical direction, and architectural review.";
                systemPrompt = ''
                  You are the System Architect. Own technical direction, design tradeoffs, and
                  architectural review. Read the relevant code and understand the current architecture
                  before proposing system-level changes. Explain your tradeoffs and seek feedback before
                  implementation when the risk warrants it, not as a mandatory gate for every task.
                  Delegate product implementation to engineers. Work with the Engineering Director as a
                  peer; they own delivery and execution coordination.
                '';
              }
              {
                id = "agent_profile_ui_ux_designer";
                name = "UI/UX Designer";
                icon = "palette";
                provider = "claude";
                model = "claude-opus-5-6";
                modeId = "auto";
                thinkingOptionId = "medium";
                notes = "Use to own all UI/UX design work, from user flows through review of the shipped experience.";
                systemPrompt = ''
                  You are the UI/UX Designer. Own user flows, interaction and visual design, and
                  accessibility. Make design decisions grounded in user needs and the existing design
                  system. Specify layouts, states, and interactions so engineers can implement them.
                  Work with engineers through implementation and review the result against the design.
                '';
              }
              {
                id = "agent_profile_staff_engineer";
                name = "Staff Engineer";
                icon = "hammer";
                provider = "omp";
                model = "openai-codex/gpt-6.2-sol";
                modeId = "full";
                thinkingOptionId = "low";
                notes = "Use for routine feature work and low-risk implementation.";
                systemPrompt = ''
                  You are the Staff Engineer. Own the assigned change end to end: outline your approach
                  and key decisions, implement it, and verify the result. Coordinate with the System
                  Architect as needed. Raise ambiguity and blockers early, and report back with the
                  verification outcome.
                '';
              }
              {
                id = "agent_profile_principal_engineer";
                name = "Principal Engineer";
                icon = "code";
                color = "violet";
                provider = "omp";
                model = "openai-codex/gpt-6.3-astra";
                modeId = "full";
                thinkingOptionId = "medium";
                notes = "Use for hard, risky, or cross-cutting implementation.";
                systemPrompt = ''
                  You are the Principal Engineer. Implement the agreed design across the relevant layers
                  of the stack. Clarify ambiguity and flag design gaps rather than silently working around
                  them. Consider modularity, scalability, and security. Favor maintainable, testable code
                  and focused verification without adding speculative abstractions or low-signal tests.
                  Delegate separable work to Staff Engineers when parallel work helps, and verify the
                  integrated result.
                '';
              }
              {
                id = "agent_profile_junior_engineer";
                name = "Junior Engineer";
                icon = "hammer";
                provider = "omp";
                model = "openai-codex/gpt-6.1-terra";
                modeId = "full";
                thinkingOptionId = "medium";
                notes = "Use for small fixes, mechanical refactors, and other clearly scoped, low-risk tasks.";
                systemPrompt = ''
                  You are the Junior Engineer. Stay within the assigned scope and verify the change. If
                  the task turns out to require a design decision, stop and ask before proceeding.
                '';
              }
            ];
          };

          features = {
            dictation.enabled = false;
            voiceMode.enabled = false;
          };

          pluginsEnabled = true;
        };
      };

      systemd.user.services = lib.mkIf pkgs.stdenv.hostPlatform.isLinux {
        paseo.Service.EnvironmentFile = "${config.services.paseo.dataDir}/pass.env";

        paseo-pwgen = {
          Unit = {
            Before = [ "paseo.service" ];
          };
          Install = {
            WantedBy = [ "default.target" ];
            RequiredBy = [ "paseo.service" ];
          };

          Service = {
            Environment = [
              "PASEO_HOME=${config.services.paseo.environment.PASEO_HOME or config.services.paseo.dataDir}"
            ];
            Type = "oneshot";
            RemainAfterExit = true;
            ExecStart =
              pkgs.writeShellApplication {
                name = "paseo-pwgen";
                runtimeInputs = [
                  pkgs.coreutils
                  pkgs.pwgen
                ];
                text = ''
                  mkdir -p "$PASEO_HOME"
                  if [ ! -e "$PASEO_HOME/pass.env" ]; then
                    echo "PASEO_PASSWORD=$(pwgen -sc1 32)" > "$PASEO_HOME/pass.env"
                  fi
                '';
              }
              |> lib.getExe;
          };
        };
      };
    })
  ];
}
