{
  config,
  lib,
  pkgs,
  utils,
  ...
}:
let
  cfg = config.services.sing-box;
  settingsFormat = pkgs.formats.json { };
in
{
  meta = {
    maintainers = with lib.maintainers; [
      nickcao
      prince213
      averagelevel
    ];
  };
  options = {
    services.sing-box = {
      enable = lib.mkEnableOption "sing-box universal proxy platform";
      package = lib.mkPackageOption pkgs "sing-box" { };
      settings = lib.mkOption {
        type = lib.types.submodule {
          freeformType = settingsFormat.type;
        };
        default = { };
        description = ''
          The sing-box configuration, see <https://sing-box.sagernet.org/configuration/> for documentation.

          Options containing secret data should be set to an attribute set
          containing the attribute `_secret` - a string pointing to a file
          containing the value the option should be set to.

          This option is mutually exclusive with `services.sing-box.settingsPath`.
        '';
      };
      settingsPath = lib.mkOption {
        type = lib.types.nullOr lib.types.path;
        default = null;
        description = ''
          Absolute path to a JSON configuration file for sing-box,
          such as `/etc/sing-box/config.json`.

          This option is mutually exclusive with `services.sing-box.settings`.
        '';
      };
      withTunOrTproxySupport = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Whether to enable Tun or Tproxy mode support.

          This adds necessary capabilities for sing-box running in Tun mode.

          Note that this won't really enable Tun mode of sing-box, you still
          need to enable it manually in the configuration of sing-box.
        '';
      };
      withProcessInfoSupport = lib.mkOption {
        type = lib.types.bool;
        default = false;
        description = ''
          Whether to enable process info support.

          This adds necessary capabilities for some route rules,
          such as `process_path`, `process_path_regex` and so on.
        '';
      };
    };
  };
  config =
    let
      hasTunOrTproxyInbound =
        (cfg ? settings.inbounds)
        && (builtins.any (
          x:
          let
            type = x.type or "";
          in
          type == "tun" || type == "tproxy"
        ) cfg.settings.inbounds);

      enableTunOrTproxySupport = cfg.withTunOrTproxySupport || hasTunOrTproxyInbound;
    in
    lib.mkIf cfg.enable {
      assertions = [
        {
          assertion = cfg.settingsPath != null -> cfg.settings == { };
          message = ''
            You have set both `services.sing-box.settings` and `services.sing-box.settingsPath`.
            These options are mutually exclusive. Please use one or the other.
          '';
        }
      ];
      warnings =
        (lib.optional (hasTunOrTproxyInbound && !cfg.withTunOrTproxySupport) ''
          Inbound that has type `tun` or `tproxy` has been found in your `services.sing-box.settings`.
          To make it work, `services.sing-box.withTunOrTproxySupport` needs to be set to `true`.
          Default is `false`, and it is now implicitly set to `true`, but explicit setting is recommended.
          Note that you can still force to set it to `false`, but it is not recommended.
        '')
        ++ (lib.optional
          (
            enableTunOrTproxySupport
            && (
              config.networking.firewall.checkReversePath == true
              || config.networking.firewall.checkReversePath == "strict"
            )
          )
          ''
            sing-box Tun or Tproxy mode may not work.
            If you want to use Tun or Tproxy mode, (i.e. `services.sing-box.withTunOrTproxySupport` is set to `true`),
            it will require `networking.firewall.checkReversePath` to be either `false` or `loose`.
            Currently it is set to ${
              if config.networking.firewall.checkReversePath == true then "`true`" else "`strict`"
            }.
            Strict reverse path filtering will cause Tun traffic to be dropped.
            See <https://wiki.nixos.org/wiki/Mihomo#Troubleshooting> or <https://wiki.nixos.org/wiki/WireGuard#NetworkManager_Proxy_client_setup> for more details.
          ''
        );
      # for polkit rules
      environment.systemPackages = [ cfg.package ];
      services.dbus.packages = [ cfg.package ];
      systemd.services.sing-box = {
        serviceConfig = {
          User = "sing-box";
          Group = "sing-box";
          StateDirectory = "sing-box";
          StateDirectoryMode = "0700";
          RuntimeDirectory = "sing-box";
          RuntimeDirectoryMode = "0700";
          WorkingDirectory = "/var/lib/sing-box";
          LoadCredential = lib.optional (cfg.settingsPath != null) "config.json:${cfg.settingsPath}";
          LimitNOFILE = "infinity";
          Restart = "on-failure";
          RestartSec = "10s";
          ExecStartPre = lib.mkIf (cfg.settings != { }) (
            let
              preStartScript = pkgs.writeShellScript "sing-box-pre-start" ''
                ${utils.genJqSecretsReplacementSnippet cfg.settings "/run/sing-box/config.json"}
                chown --reference=/run/sing-box /run/sing-box/config.json
              '';
            in
            "+${preStartScript} "
          );
          ExecStart =
            let
              confDir = if cfg.settingsPath != null then "\${CREDENTIALS_DIRECTORY}" else "\${RUNTIME_DIRECTORY}";
            in
            "${lib.getExe cfg.package} -D \${STATE_DIRECTORY} -C ${confDir} run";
          CapabilityBoundingSet =
            (lib.optionals enableTunOrTproxySupport [
              "CAP_NET_ADMIN"
              "CAP_NET_RAW"
              "CAP_NET_BIND_SERVICE"
            ])
            ++ (lib.optionals cfg.withProcessInfoSupport [
              "CAP_SYS_PTRACE"
              "CAP_DAC_READ_SEARCH"
            ]);
          AmbientCapabilities =
            (lib.optionals enableTunOrTproxySupport [
              "CAP_NET_ADMIN"
              "CAP_NET_RAW"
              "CAP_NET_BIND_SERVICE"
            ])
            ++ (lib.optionals cfg.withProcessInfoSupport [
              "CAP_SYS_PTRACE"
              "CAP_DAC_READ_SEARCH"
            ]);
        };
        after = [
          "network.target"
          "nss-lookup.target"
          "network-online.target"
        ];
        requires = [ "network-online.target" ];
        wantedBy = [ "multi-user.target" ];
      };
      users = {
        users.sing-box = {
          isSystemUser = true;
          group = "sing-box";
          home = "/var/lib/sing-box";
        };
        groups.sing-box = { };
      };
    };
}
