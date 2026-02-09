{
  description = "Flask web server - Ubuntu dev, Raspberry Pi production";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/nixos-unstable";
    flake-utils.url = "github:numtide/flake-utils";
  };

  outputs = { self, nixpkgs, flake-utils }:
    flake-utils.lib.eachSystem [ "x86_64-linux" "aarch64-linux" ] (system:
      let
        pkgs = nixpkgs.legacyPackages.${system};
        python = pkgs.python311;
        
        # Production Python with dependencies
        pythonWithPackages = python.withPackages (ps: with ps; [
          flask
          gunicorn
          python-dotenv
        ]);

        # Development Python with extra tools
        pythonDev = python.withPackages (ps: with ps; [
          flask
          gunicorn
          python-dotenv
          pytest
          pytest-cov
          black
          pylint
        ]);

      in
      {
        # Development environment (Ubuntu)
        devShells.default = pkgs.mkShell {
          buildInputs = [
            pythonDev
            pkgs.git
            pkgs.curl
          ];

          shellHook = ''
            echo "🐍 Flask Development Environment"
            echo "================================"
            echo "System: ${system}"
            echo "Python: $(python --version)"
            echo ""
            echo "Commands:"
            echo "  python app/main.py     - Run dev server"
            echo "  pytest                 - Run tests"
            echo "  black .                - Format code"
            echo ""
          '';
        };

        # Production environment (Raspberry Pi)
        devShells.production = pkgs.mkShell {
          buildInputs = [
            pythonWithPackages
            pkgs.git
          ];

          shellHook = ''
            echo "🥧 Flask Production Environment"
            echo "=============================="
            echo "System: ${system}"
            echo "Python: $(python --version)"
            echo ""
            echo "Commands:"
            echo "  gunicorn -w 2 -b 0.0.0.0:5000 app.main:app"
            echo ""
          '';
        };

        # Production package
        packages.default = pkgs.writeShellScriptBin "flask-server" ''
          #!${pkgs.bash}/bin/bash
          cd /var/lib/flask-server
          exec ${pythonWithPackages}/bin/gunicorn \
            --workers 2 \
            --bind 0.0.0.0:5000 \
            --timeout 60 \
            --access-logfile - \
            --error-logfile - \
            app.main:app
        '';

        # Runnable app
        apps.default = {
          type = "app";
          program = "${self.packages.${system}.default}/bin/flask-server";
        };
      }
    ) // {
      # NixOS module for Raspberry Pi
      nixosModules.default = { config, lib, pkgs, ... }:
        with lib;
        let
          cfg = config.services.flask-server;
        in {
          options.services.flask-server = {
            enable = mkEnableOption "Flask web server";
            
            port = mkOption {
              type = types.int;
              default = 5000;
              description = "Port to listen on";
            };

            workers = mkOption {
              type = types.int;
              default = 2;
              description = "Number of Gunicorn workers";
            };
          };

          config = mkIf cfg.enable {
            systemd.services.flask-server = {
              description = "Flask Web Server";
              after = [ "network.target" ];
              wantedBy = [ "multi-user.target" ];
              
              serviceConfig = {
                Type = "simple";
                User = "flask";
                Group = "flask";
                WorkingDirectory = "/var/lib/flask-server";
                ExecStart = "${pkgs.python311.withPackages (ps: with ps; [ flask gunicorn python-dotenv ])}/bin/gunicorn -w ${toString cfg.workers} -b 0.0.0.0:${toString cfg.port} app.main:app";
                Restart = "always";
                RestartSec = "10s";
              };
            };

            users.users.flask = {
              isSystemUser = true;
              group = "flask";
              home = "/var/lib/flask-server";
              createHome = true;
            };

            users.groups.flask = {};

            # Open firewall
            networking.firewall.allowedTCPPorts = [ cfg.port ];
          };
        };
    };
}