"""One temporary sandbox login in the dedicated X display and network namespace."""
import os
import re
from pathlib import Path
import socket
import subprocess
import time

from PIL import ImageGrab
from local import sandbox


def key(*args):
    subprocess.run(["xdotool", *args], check=True, timeout=5)


def login_visible():
    # The disposable screen has a fixed resolution, locale and UI scale.
    # Never save the login page or its input fields.
    with ImageGrab.grab(xdisplay=":75") as screen:
        if screen.size != (1280, 720):
            raise RuntimeError("Unexpected virtual screen geometry")
        pixels = screen.load()

        def gold_text(y):
            return sum(r > 180 and g > 145 and b < 90
                       for x in range(558, 722) for row in range(y-11, y+12)
                       for r, g, b in [pixels[x, row][:3]]) > 25

        # The narrator dialog obscures the Password and Remember Account labels.
        return all(gold_text(y) for y in (290, 362, 450, 494))


def wait_for_login(client, burralis=False):
    deadline = time.monotonic() + (150 if burralis else 55)
    next_skip = deadline
    while time.monotonic() < deadline:
        if client.poll() is not None:
            name = "Burralis" if burralis else "Wine"
            raise SystemExit(f"{name} exited before the login screen ({client.returncode})")
        if login_visible():
            time.sleep(0.5)
            if login_visible():
                return
        if next_skip == deadline and ("Present mode:" in Path("wine.log").read_text(errors="replace")
                                      or (burralis and Path("World/_retail_/Logs/Connection.log").exists())):
            next_skip = time.monotonic() + 5
        if time.monotonic() >= next_skip:
            key("key", "Escape")
            next_skip = time.monotonic() + 3
        time.sleep(0.4)
    raise SystemExit("No recognizable login screen. No test values were entered.")


def realm_visible(screen, empty):
    """Match the realm dialog heading and its first row on this fixed-scale display."""
    pixels = screen.load()

    def colored(x1, x2, y, is_gold):
        count = 0
        for row in range(y - 7, y + 8):
            for x in range(x1, x2):
                r, g, b = pixels[x, row][:3]
                if g > 145 and b < 90 and (r > 175 if is_gold else r < 80):
                    count += 1
        return count > 25

    # 70961 draws a gold realm name and no count for an empty account.
    # A populated account has a green name and a white count under Characters.
    has_count = sum(min(pixels[x, y][:3]) > 140 for x in range(688, 722)
                    for y in range(190, 207)) > 6
    return (has_count == (not empty) and colored(600, 702, 146, True)
            and colored(395, 466, 198, empty)
            and colored(603, 654, 198, True) and colored(797, 830, 198, False))


def wait_for_realm(log, empty):
    deadline = time.monotonic() + 15
    while time.monotonic() < deadline:
        time.sleep(0.5)
        with ImageGrab.grab(xdisplay=":75") as screen:
            if realm_visible(screen, empty):
                screen.save("realm-selection.png")
                return
        lines = log.read_text(errors="replace") if log.exists() else ""
        errors = re.findall(r'Fatal login error received result="([A-Z0-9_ ()]+)"', lines)
        if errors:
            raise SystemExit(f"Login failed before realm selection ({errors[-1]})")
    raise SystemExit("No recognizable Sandbox row in the realm selection window")


def wait_for_join():
    deadline = time.monotonic() + 10
    last = "realm selection"
    while time.monotonic() < deadline:
        time.sleep(0.25)
        events = Path("server.log").read_text(errors="replace").splitlines()
        if "Issued local realm join ticket" not in events:
            continue
        events = events[events.index("Issued local realm join ticket") + 1:]
        if "invalid session proof" in events:
            return False
        if "invalid encryption ack" in events:
            raise SystemExit("World login failed at the encryption acknowledgment")
        if "Sent encrypted roster" in events:
            print("The client requested the encrypted roster. UI display remains unverified.")
            return True
        last = "realm join ticket"
        for stage in ("Verified world session proof", "Sent signed encryption request",
                      "Received encryption acknowledgment"):
            if stage in events:
                last = stage
    raise SystemExit(f"World join stopped after {last}")


def check_rejected_join(client, log):
    # Connection.log is buffered. Quit from the English login menu to flush it.
    for _ in range(16):
        time.sleep(0.25)
        if login_visible():
            break
    else:
        raise SystemExit("Server rejected the proof, but the login screen did not return")
    print("The client returned to the account login screen.")
    key("key", "Escape")
    time.sleep(0.6)
    key("mousemove", "640", "440")
    time.sleep(0.3)
    key("click", "1")
    try:
        client.wait(timeout=25)
    except subprocess.TimeoutExpired:
        raise SystemExit("Client did not exit cleanly after the rejected join")
    lines = log.read_text(errors="replace") if log.exists() else ""
    # 70961 lacks the structured join result used in 71423. Require evidence
    # from the ticket issuer, the world socket and the proof verifier in order.
    events = Path("server.log").read_text(errors="replace").splitlines()
    issued = events.index("Issued local realm join ticket")
    rejected = events.index("invalid session proof", issued)
    if not any(event.startswith("World handshake ") for event in events[issued + 1:rejected]):
        raise SystemExit("Missing world handshake before proof rejection")
    if any("hasJoinData=" in line and "joinToken=" in line and
           re.search(r'\bcode="ERROR_OK\b', line) for line in lines.splitlines()):
        print("Client recorded ERROR_OK for the realm join RPC.")
    else:
        print("No structured client confirmation of the realm join RPC.")
    print("The world server accepted the join ticket and rejected the session proof.")


def interactive_login(client):
    print("Local account logged in. Close the sandbox window to exit (10 minute limit).")
    deadline = time.monotonic() + 600
    reported = set()
    messages = {
        "Issued local realm join ticket": "Joining Sandbox.",
        "invalid session proof": "World login failed. The server rejected the session proof.",
        "Verified world session proof": "World session proof accepted.",
        "Sent signed encryption request": "Sent signed encryption request.",
        "invalid encryption ack": "World login failed at the encryption acknowledgment.",
        "Received encryption acknowledgment": "World encryption acknowledged.",
        "Sent encrypted roster": "The client requested the character list.",
        "Selected sandbox character": "The client requested Test.",
        "Verified instance session proof": "Instance session proof accepted.",
        "Instance encryption acknowledged": "Instance encryption acknowledged.",
        "Sent map, clock and active player on instance": "Sent the initial map and player.",
        "World clock acknowledged": "World clock acknowledged.",
        "Client selected active mover": "Client selected Test as its active mover.",
        "Active mover initialized": "Movement initialization acknowledged.",
        "Loading screen hidden map=0": "Client dismissed the map 0 loading screen.",
        "world session timed out": "The in-world connection timed out.",
    }
    demo = os.environ.get("RETAIL_FIELD_DEMO") == "1"
    if demo:
        messages["Loading screen hidden map=0"] = "Field demo ready. Walk forward twice, stopping between steps."
    updates = []
    with Path("server.log").open(errors="replace") as log:
        while time.monotonic() < deadline:
            for line in log:
                event = line.strip()
                if demo and event.startswith("Sent self VALUES "):
                    print(event)
                    updates.append(event)
                if event in messages and event not in reported:
                    print(messages[event])
                    reported.add(event)
            if client.poll() is not None:
                break
            time.sleep(0.25)
        else:
            print("Local session ended after 10 minutes.")
    if "Issued local realm join ticket" in reported and "Sent encrypted roster" not in reported:
        raise SystemExit("World login ended before the character list.")

    if demo and ("Loading screen hidden map=0" not in reported or updates != [
        "Sent self VALUES body=76 health=60 xp=100 titleWords=2 dailyQuests=1",
        "Sent self VALUES body=63 health=100 xp=0 titleWords=0 dailyQuests=0",
    ]):
        raise SystemExit("Field demo incomplete. Enter World and start moving forward twice.")


def run():
    trust = Path("trust")
    if (socket.if_nameindex() != [(1, "lo")] or os.environ.get("DISPLAY") != ":75" or
            not trust.samefile("/etc/ssl/certs") or any(trust.iterdir()) or
            socket.gethostbyname("realm.test") != "127.0.0.1"):
        raise SystemExit("Missing private display, loopback or trust directory")
    folder = Path("World/_retail_")
    log = folder / "Logs/Connection.log"
    profile = Path("/home/build.json") if Path("/home/build.json").is_file() else None
    empty = os.environ.get("RETAIL_EMPTY") == "1"
    with sandbox(empty=empty, login_port=1119, probe_ca=trust, build_profile=profile) as app, \
            open("wine.log", "w") as output:
        subprocess.run(["openssl", "rehash", str(trust)], check=True)
        launcher = "Burralis Game Launcher.exe"
        burralis = (folder / launcher).is_file()
        command = ["wineconsole", launcher, "--"] if burralis else ["Wow.exe"]
        print("Starting the isolated client via", launcher if burralis else command[0])
        if burralis:
            print("Answer the launcher prompts in the test window. External networking is disabled.")
        client = subprocess.Popen(["wine", *command, "-windowed", "-d3d11"], cwd=folder,
                                  stdout=output, stderr=output, stdin=subprocess.DEVNULL)
        try:
            if burralis:
                # The console closes as soon as the game starts. Status zero alone
                # is inconclusive, so monitor the private Wine session until exit.
                status = client.wait(timeout=180)
                if status:
                    raise SystemExit(f"Burralis exited with status {status}")
                client = subprocess.Popen(["wineserver", "-w"])
            wait_for_login(client, burralis)
            print("Login screen ready")
            key("type", "--delay", "35", "localtest@example.invalid")
            key("key", "Tab")
            subprocess.run(["xdotool", "type", "--delay", "30", "--file", "-"],
                           input=app.passcode, text=True, check=True, timeout=5)
            key("key", "Return")
            wait_for_realm(log, empty)
            print("Verified the realm selection window.")
            if os.environ.get("RETAIL_TRY_JOIN") == "1":
                key("mousemove", "431", "198")
                time.sleep(0.4)
                key("click", "--repeat", "2", "--delay", "100", "1")
                if not wait_for_join():
                    check_rejected_join(client, log)
                    if profile:
                        raise SystemExit("World proof rejected with the supplied build profile")
                    print("Reproduced proof rejection with a generated sandbox build key.")
            elif os.environ.get("RETAIL_INTERACTIVE") == "1":
                interactive_login(client)
        finally:
            subprocess.run(["wineserver", "-k"], timeout=5)
            client.wait(timeout=5)


if __name__ == "__main__":
    run()
