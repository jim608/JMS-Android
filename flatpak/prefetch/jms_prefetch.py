"""Optional host-side prefetch for an explicitly selected JMS user Flatpak."""

import argparse
import os
import subprocess
import sys

APP = "com.jim608.jms"
REPOSITORIES = {
    "stable": "https://jim608.github.io/JMS-Linux/flatpak/repo/",
    "beta": "https://jim608.github.io/JMS-Linux/flatpak/beta/",
}
NM = "org.freedesktop.NetworkManager"
NETWORK = (
    "busctl", "--system", "--auto-start=no", "get-property",
    NM, "/org/freedesktop/NetworkManager", NM,
    "State", "PrimaryConnectionType", "Metered", "ActivatingConnection",
)
UPDATE = ("flatpak", "update", "--user", "--app", "--noninteractive",
          "--no-deploy", "--no-related", "--no-deps")


def read(*command):
    result = subprocess.run(command, stdin=subprocess.DEVNULL, capture_output=True,
                            text=True, check=True, timeout=10)
    if result.stderr.strip():
        raise ValueError("Uncertain host state")
    return result.stdout.splitlines()


def installed(branch, ref):
    if read("flatpak", "info", "--user", "--show-ref", ref) != [ref]:
        return False
    origin, = read("flatpak", "info", "--user", "--show-origin", ref)
    rows = read("flatpak", "remotes", "--user", "--columns=name:full,options:full,url:full")
    remote, = [row.split("\t") for row in rows if row.startswith(origin + "\t")]
    return (bool(origin) and len(remote) == 3
            and remote[2].rstrip("/") + "/" == REPOSITORIES[branch]
            and "no-gpg-verify" not in remote[1] and "disabled" not in remote[1])


def permitted():
    # networkmanager.dev/docs/api/latest/nm-dbus-types.html
    # NM_STATE_CONNECTED_GLOBAL, explicit NM_METERED_NO (not GUESS_NO),
    # and no connection currently replacing the primary route.
    state, transport, metered, activating = read(*NETWORK)
    if (state != "u 70" or metered != "u 2" or activating != 'o "/"'
            or transport not in {'s "802-11-wireless"', 's "802-3-ethernet"'}):
        return False
    for row in read("flatpak", "ps", "--columns=application:full,pid"):
        app, pid = row.split()
        if app == APP or app.count(".") < 2 or not pid.isdecimal() or int(pid) < 1:
            return False
    return True


def prefetch(ref):
    # Stop only our own download if playback could start or the link changes.
    with subprocess.Popen((*UPDATE, ref), stdin=subprocess.DEVNULL,
                          stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL) as process:
        try:
            while True:
                try:
                    return process.wait(timeout=10)
                except subprocess.TimeoutExpired:
                    if not permitted():
                        print("JMS prefetch interrupted by activity or network policy.")
                        return 0
        finally:
            if process.poll() is None:
                process.terminate()


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("branch", choices=tuple(REPOSITORIES))
    parser.add_argument("--dry-run", action="store_true")
    args = parser.parse_args(argv)
    if (sys.platform != "linux" or os.geteuid() == 0 or
            "FLATPAK_ID" in os.environ or os.path.exists("/.flatpak-info")):
        print("Run on the Linux host as the desktop user.", file=sys.stderr)
        return 1
    ref = f"app/{APP}/x86_64/{args.branch}"
    try:
        if not installed(args.branch, ref):
            print("No matching official JMS user installation found.")
            return 0
        if not permitted():
            print("JMS is running or the network is unsuitable.")
            return 0
        if args.dry_run:
            print("Would run", *UPDATE, ref)
            return 0
        return prefetch(ref)
    except (OSError, ValueError, subprocess.SubprocessError):
        print("JMS could not verify the host or run Flatpak.", file=sys.stderr)
        return 1


if __name__ == "__main__":
    raise SystemExit(main())
