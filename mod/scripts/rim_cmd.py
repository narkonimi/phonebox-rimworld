import sys
import requests

CMD_PORT = 8771
cmd = sys.argv[1] if len(sys.argv) > 1 else ""


def send(payload):
    try:
        r = requests.post(f"http://127.0.0.1:{CMD_PORT}/cmd", json=payload, timeout=2)
        print("SENT", payload, "->", r.status_code)
    except Exception as e:
        print("SEND ERR:", e)


if cmd == "work-priority":
    n = sys.argv[2] if len(sys.argv) > 2 else "0"
    send({"cmd": "work-priority", "packed": int(n)})
elif cmd == "speed":
    v = sys.argv[2] if len(sys.argv) > 2 else "0"
    send({"cmd": "speed", "value": int(v)})
elif cmd == "step":
    v = sys.argv[2] if len(sys.argv) > 2 else "60"
    send({"cmd": "step", "ticks": int(v)})
elif cmd == "save":
    send({"cmd": "save"})
else:
    print("UNKNOWN CMD:", cmd)