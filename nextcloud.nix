# This module configures a NextCloud instance.

{ config, lib, pkgs, ... }:

with lib;

let

  cfg = config.my.services.nextcloud;

  postgresVersion = 18;
  prepareForNextPostgresVersion = false;

in {

  options.my.services.nextcloud = {
    domainName = mkOption {
      default = null;
      description = "domain name for NextCloud (must be given to enable the service)";
      type = types.nullOr types.str;
    };
  };

  config = mkIf (cfg.domainName != null) {

    services.nginx.virtualHosts.${cfg.domainName} = {
      forceSSL = true;
      enableACME = true;

      extraConfig = ''
        add_header Strict-Transport-Security "max-age=15768000; includeSubDomains" always; # six months
      '';
      # NOTE: the rest is configured by services.nextcloud.enable
    };

    services.nextcloud = {
      enable = true;
      hostName = cfg.domainName;
      package = pkgs.nextcloud35;

      database.createLocally = true;

      # NOTE: services.nextcloud.config is only used for the initial setup, afterwards Nextcloud's stateful config takes precedence
      config = {
        dbtype = "pgsql";
        dbuser = "nextcloud";
        dbname = "nextcloud";
        adminpassFile = toString /var/lib/nextcloud-root-password;
        adminuser = "root";
      };

      settings = {
        maintenance_window_start = 3; # perform background maintenance tasks starting at 3AM, after borgbackup-root (at 02:00)
        overwriteprotocol = "https";
        default_phone_region = "DE";
      };

      phpOptions = {
        "opcache.interned_strings_buffer" = "16"; # in MiB; default is 8, but NextCloud admin panel told me to increase it
        "session.upload_progress.enabled" = "Off"; # php2shell mitigation
      };
    };

    services.postgresql = {
      package = pkgs."postgresql_${toString postgresVersion}";
      dataDir = "/var/lib/postgresql/${toString postgresVersion}";
    };

    environment.systemPackages = mkIf prepareForNextPostgresVersion [
      (let
        oldPgVersion = toString postgresVersion;
        newPgVersion = toString (postgresVersion + 1);

        oldPgPackage = pkgs."postgresql_${oldPgVersion}";
        newPgPackage = pkgs."postgresql_${newPgVersion}";

        oldPgData = "/var/lib/postgresql/${oldPgVersion}";
        newPgData = "/var/lib/postgresql/${newPgVersion}";
      in pkgs.writeScriptBin "upgrade-pg-cluster" ''
        set -eux
        systemctl stop postgresql.service phpfpm-nextcloud.service

        install -d -m 0700 -o postgres -g postgres "${newPgData}"
        cd "${newPgData}"
        sudo -u postgres "${newPgPackage}/bin/initdb" -D "${newPgData}" ${lib.escapeShellArgs config.services.postgresql.initdbArgs}

        sudo -u postgres "${newPgPackage}/bin/pg_upgrade" \
          --old-datadir "${oldPgData}" --new-datadir "${newPgData}" \
          --old-bindir "${oldPgPackage}/bin" --new-bindir "${newPgPackage}/bin" \
          "$@"
      '')
    ];

  };

}
