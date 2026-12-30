"""A synthetic Wi-Fi Display sink. No capture, real Wi-Fi, or off-host traffic."""
import socket
import subprocess
import sys
import time

HOST = "127.0.0.1"
direct = "--direct" in sys.argv[2:]
with socket.socket() as mice, socket.socket(type=socket.SOCK_DGRAM) as media:
    mice.setsockopt(socket.SOL_SOCKET, socket.SO_REUSEADDR, 1)
    mice.bind((HOST, 0 if direct else 7250))
    mice.listen()
    mice.settimeout(15)
    media.setsockopt(socket.SOL_SOCKET, socket.SO_RCVBUF, 512 * 1024)
    media.bind((HOST, 0))
    media.settimeout(5)
    port = media.getsockname()[1]
    child = subprocess.Popen([sys.argv[1], "--loopback"] + sys.argv[2:])
    try:
        with (socket.socket() if direct else mice.accept()[0]) as signal:
            signal.settimeout(6)
            control = signal.makefile("rb")
            def receive_notice(command):
                size = int.from_bytes(control.read(2), "big")
                assert 4 <= size <= 1024
                raw = control.read(size - 2)
                assert raw[:2] == bytes([1, command])
                raw = raw[2:]
                fields = {}
                while raw:
                    n = int.from_bytes(raw[1:3], "big")
                    assert n > 0 and len(raw) >= 3 + n
                    fields[raw[0]] = raw[3:3+n]
                    raw = raw[3+n:]
                return fields
            if direct:
                end = time.monotonic() + 8
                while True:
                    try:
                        rtsp = socket.create_connection((HOST, 17236), timeout=1)
                        break
                    except ConnectionRefusedError:
                        if time.monotonic() >= end:
                            raise
                        time.sleep(0.05)
            else:
                msg = receive_notice(1)
                assert len(msg[3]) == 16
                rtsp = socket.create_connection((HOST, int.from_bytes(msg[2], "big")), timeout=6)
            rtsp.settimeout(6)
            with rtsp as sock:
                buf = sock.makefile("rb")
                def receive(method):
                    line = buf.readline()
                    assert line.startswith(method.encode()), (method, line)
                    headers = {}
                    while True:
                        field = buf.readline()
                        if field == b"\r\n":
                            break
                        k, v = field.decode().split(":", 1)
                        headers[k.lower()] = v.strip()
                    return headers, buf.read(int(headers.get("content-length", 0)))
                def write(method, seq, body="", extra=""):
                    text = f"{method}\r\nCSeq: {seq}\r\n{extra}Content-Length: {len(body)}\r\n\r\n{body}"
                    sock.sendall(text.encode())
                ok = "RTSP/1.0 200 OK"
                headers, _ = receive("OPTIONS")
                write(ok, headers["cseq"])
                write("OPTIONS * RTSP/1.0", 1)
                receive(ok)
                headers, _ = receive("GET_PARAMETER")
                write(ok, headers["cseq"], "wfd_video_formats: 00 00 02 10 00000080 00000000 00000000 00 0000 0000 00 none none\r\n"
                      "wfd_audio_codecs: AAC 00000001 00\r\n"
                      f"wfd_client_rtp_ports: RTP/AVP/UDP;unicast {port} 0 mode=play\r\n")
                for method in (b"wfd_presentation_URL", b"wfd_trigger_method: SETUP"):
                    headers, body = receive("SET_PARAMETER")
                    assert method in body
                    if method == b"wfd_presentation_URL":
                        assert b"wfd_video_formats: 38 00 02 04 00000080" in body
                    write(ok, headers["cseq"])
                uri = f"rtsp://{HOST}/wfd1.0/streamid=0 RTSP/1.0"
                write("SETUP " + uri, 2, extra=f"Transport: RTP/AVP/UDP;unicast;client_port={port}\r\n")
                headers, _ = receive(ok)
                sid = headers["session"].split(";")[0]
                source = int(headers["transport"].split("server_port=")[1])
                write("PLAY " + uri, 3, extra=f"Session: {sid}\r\n")
                receive(ok)
                pids = set()
                deadline = time.monotonic() + 6
                while len(pids) < 4 and time.monotonic() < deadline:
                    try: packet, address = media.recvfrom(2048)
                    except socket.timeout: raise RuntimeError((pids,child.poll()))
                    assert address == (HOST, source)
                    assert packet[:2] == bytes([0x80, 33]) and (len(packet) - 12) % 188 == 0
                    for i in range(12, len(packet), 188):
                        assert packet[i] == 0x47
                        pids.add(int.from_bytes(packet[i+1:i+3], "big") & 8191)
                print(pids)
                assert pids == {0, 256, 4113, 4352}
                write("TEARDOWN " + uri, 4, extra=f"Session: {sid}\r\n")
                receive(ok)
                if not direct:
                    assert receive_notice(2)[3] == msg[3]
                assert child.wait(timeout=6) == 0
                print("PASS loopback", "direct" if direct else "MS-MICE", "WFD control, RTP video/audio, teardown")
    finally:
        if child.poll() is None:
            child.terminate()
            child.wait(timeout=5)
