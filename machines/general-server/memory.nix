{ pkgs, ... }:
let
  textDir = "/run/cgroup-memory";

  # Writes the memory and the swap of each cgroup for the node exporter, every
  # 15 s. The label is the cgroup path, for example
  # "system.slice/nightsky-api.service". On 2026-12-05 the memory became full
  # and the server froze, and no data showed which service took the memory.
  cgroupMemory = pkgs.writeShellScript "cgroup-memory" ''
    set -u
    shopt -s nullglob
    out=${textDir}/cgroup.prom
    while true; do
      {
        echo "# HELP cgroup_memory_current_bytes Memory of the cgroup (memory.current)."
        echo "# TYPE cgroup_memory_current_bytes gauge"
        echo "# HELP cgroup_memory_swap_current_bytes Swap of the cgroup (memory.swap.current)."
        echo "# TYPE cgroup_memory_swap_current_bytes gauge"
        for dir in /sys/fs/cgroup/*/ /sys/fs/cgroup/*/*/ /sys/fs/cgroup/user.slice/*/*/; do
          [ -r "$dir/memory.current" ] || continue
          name=''${dir#/sys/fs/cgroup/}
          name=''${name%/}
          name=''${name//\\/\\\\}
          read -r mem < "$dir/memory.current" || continue
          echo "cgroup_memory_current_bytes{cgroup=\"$name\"} $mem"
          if [ -r "$dir/memory.swap.current" ] && read -r swap < "$dir/memory.swap.current"; then
            echo "cgroup_memory_swap_current_bytes{cgroup=\"$name\"} $swap"
          fi
        done
      } > "$out.tmp"
      mv "$out.tmp" "$out"
      sleep 15
    done
  '';
in
{
  # systemd-oomd stops the service that causes the memory pressure when
  # system.slice waits on memory for more than 80% of the time during 30 s.
  # Without it, a full memory stops the whole server, and only a reboot helps.
  # The root slice stays off: its swap rule would stop a service each time the
  # zram swap is 90% full, and that is the normal state of this server.
  systemd.oomd.enableSystemSlice = true;

  services.prometheus.exporters.node = {
    enabledCollectors = [ "textfile" ];
    extraFlags = [ "--collector.textfile.directory=${textDir}" ];
  };

  systemd.services.cgroup-memory = {
    description = "Memory of each cgroup for the node exporter";
    wantedBy = [ "multi-user.target" ];
    serviceConfig = {
      ExecStart = cgroupMemory;
      User = "node-exporter";
      Group = "node-exporter";
      RuntimeDirectory = "cgroup-memory";
      RuntimeDirectoryMode = "0755";
      Restart = "always";
      RestartSec = 5;
      ProtectSystem = "strict";
      ProtectHome = true;
      PrivateTmp = true;
      NoNewPrivileges = true;
    };
  };
}
