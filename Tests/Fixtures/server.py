"""Deterministic stdio peer for Edit tests."""
import json
import os
import sys
import time


def send(**fields):
    body = json.dumps(dict(jsonrpc="2.0", **fields), ensure_ascii=False).encode()
    sys.stdout.buffer.write(f"Content-Length: {len(body)}\r\n\r\n".encode() + body)
    sys.stdout.buffer.flush()


mode = sys.argv[1]
stream = sys.stdin.buffer
while line := stream.readline():
    size = int(line.split(b":")[1])
    assert stream.readline() == b"\r\n"
    packet = json.loads(stream.read(size))
    method = packet["method"]
    params = packet["params"]
    with open("events", "a") as log:
        print(os.getpid(), mode, method, json.dumps(params), file=log)
    if method == "initialize":
        if mode == "hang":
            time.sleep(30)
        if mode == "crash":
            sys.exit(1)
        if mode == "bad":
            print("bad\r\n\r\n", flush=True)
            continue
        sys.stderr.write("!" * 100000)
        sync = dict(openClose=True, change=2 if mode == "incremental" else 1,
                    save=dict(includeText=True))
        capabilities = dict(textDocumentSync=sync)
        if mode in ("navigation", "delay"):
            capabilities.update(hoverProvider=True, definitionProvider={"workDoneProgress": True})
        if mode in ("native", "fallback", "stub"):
            capabilities["definitionProvider"] = True
            capabilities["implementationProvider"] = {"workDoneProgress": True} if mode == "native" else True
        send(id=packet["id"], result=dict(capabilities=capabilities))
    elif method in ("textDocument/didOpen", "textDocument/didChange"):
        doc = params["textDocument"]
        start = dict(line=0, character=0)
        end = dict(line=0, character=1)
        item = dict(message=mode, severity=1, code=42, range=dict(start=start, end=end))
        for delta in (0, -1):
            send(method="textDocument/publishDiagnostics",
                 params=dict(uri=doc["uri"], version=doc["version"] + delta,
                             diagnostics=[item] if not delta else []))
    elif method == "textDocument/hover":
        if mode == "delay":
            delayed = packet["id"]
        else:
            send(id=packet["id"], result=dict(contents=dict(kind="plaintext", value="symbol: int")))
    elif method == "$/cancelRequest" and mode == "delay":
        # A server may finish a cancelled request and reply after the caller has moved on.
        send(id=delayed, result=dict(contents="stale"))
    elif method == "textDocument/implementation":
        span = dict(start=start, end=end)
        link = dict(targetUri=params["textDocument"]["uri"], targetRange=span,
                    targetSelectionRange=span)
        send(id=packet["id"], result=[link] if mode == "native" else None)
    elif method == "textDocument/definition" and mode in ("fallback", "stub"):
        source = dict(uri=params["textDocument"]["uri"], range=dict(start=start, end=end))
        stub = dict(source, uri=source["uri"] + "i")
        send(id=packet["id"], result=[stub, source] if mode == "fallback" else [stub])
    elif method == "textDocument/definition":
        if mode == "delay":
            time.sleep(0.15)
        send(id=packet["id"], result=dict(uri=params["textDocument"]["uri"],
                                          range=dict(start=start, end=end)))
    elif method == "echo":
        if "held" not in globals():
            held = packet
        else:
            for request in (packet, held):
                send(id=request["id"], result=request["params"])
    elif method == "shutdown":
        send(id=packet["id"], result=None)
    elif method == "exit":
        break
