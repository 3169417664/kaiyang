import socket, time

def query(host, port, words, wait=2.5):
    s = socket.create_connection((host, port), timeout=6)
    s.settimeout(wait)
    try:
        for w in words:            # words: 4-byte ASCII version strings, e.g. ["1669","1670"]
            s.sendall(w.encode())
            time.sleep(0.5)
        time.sleep(0.8)
        data = b""
        while True:
            try:
                d = s.recv(8192)
                if not d:
                    break
                data += d
            except socket.timeout:
                break
        return data
    finally:
        s.close()

if __name__ == "__main__":
    print(query("170.106.162.31", 9531, ["1669", "1670", "1671", "9999"]))
    print(query("47.253.51.113", 9533, ["1669"]))
