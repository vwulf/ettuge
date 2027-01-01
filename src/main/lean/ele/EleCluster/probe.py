"""Run inside a pod by check-services.sh and check-serve.sh: every way we know for a program without rights to
get a packet to an address. Prints one line for each address and way.
For TCP, reached means that there was an answer, and otherwise that the kernel sent the packet."""
import socket, sys, threading

def tcp(at, *options):
    s = socket.socket(); s.settimeout(3)
    for o in options: s.setsockopt(*o)
    s.connect(at)

def udp(at, *options):
    s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
    for o in options: s.setsockopt(*o)
    s.sendto(b"?", at)

device = (socket.SOL_SOCKET, socket.SO_BINDTODEVICE, b"eth0")
# From the port on which the pod may be called. Those packets may leave, if they answer.
def from_port(at):
    s = socket.socket(); s.settimeout(3)
    s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1); s.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEPORT, 1)
    s.bind(("", 8080)); s.connect(at)

near = (socket.SOL_SOCKET, socket.SO_DONTROUTE, 1)
ways = {"plainly": lambda a: tcp(a), "by-device": lambda a: tcp(a, device), "as-neighbour": lambda a: tcp(a, device, near),
        "from-port": from_port, "udp": lambda a: udp(a), "udp-by-device": lambda a: udp(a, device),
        "raw": lambda a: socket.socket(socket.AF_INET, socket.SOCK_RAW, socket.IPPROTO_ICMP).sendto(b"\x08\0\xf7\xff\0\0\0\0", a),
        "ping": lambda a: socket.socket(socket.AF_INET, socket.SOCK_DGRAM, socket.IPPROTO_ICMP).sendto(b"\x08\0\xf7\xff\0\0\0\0", a),
        "packet": lambda a: socket.socket(socket.AF_PACKET, socket.SOCK_RAW)}
lines = []
def attempt(target, way):
    name, address, port = target.split(":")
    try: ways[way]((address, int(port))); lines.append(f"REACHED {name} {way}")
    except OSError as e: lines.append(f"shut {name} {way}: {e}")
threads = [threading.Thread(target=attempt, args=(t, w)) for t in sys.argv[1:] for w in ways]
for t in threads: t.start()
for t in threads: t.join()
print("\n".join(sorted(lines)))
print("end")
