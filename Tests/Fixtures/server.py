"""Deterministic stdio peer for edit tests."""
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
pending_replies = {}
while line := stream.readline():
    size = int(line.split(b":")[1])
    assert stream.readline() == b"\r\n"
    packet = json.loads(stream.read(size))
    if "method" not in packet:
        if mode == "detached" and packet["id"] == "files":
            files = packet["result"][0]["detachedFiles"]
        with open("events", "a") as log:
            print("response", json.dumps(packet), file=log)
        continue
    method = packet["method"]
    params = packet.get("params")
    with open("events", "a") as log:
        print(os.getpid(), mode, method, json.dumps(params), file=log)
    if mode == "recover" and method == "textDocument/didChange" and not os.path.exists("interrupted"):
        open("interrupted", "w").close()
        print("bad\r\n\r\n", flush=True)
        continue
    if method == "initialize":
        if mode == "detached":
            assert params["capabilities"]["workspace"]["configuration"]
            files = params["initializationOptions"]["detachedFiles"]
        if mode == "settings":
            send(id=42, method="workspace/configuration", params=dict(items=[dict(section="file"),dict(section="unknown"),dict(section="file",scopeUri="file:///outside")]))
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
        if mode in ("visual", "long-hint", "reject-hints"):
            capabilities["inlayHintProvider"] = dict(resolveProvider=True)
            capabilities["semanticTokensProvider"]=dict(legend=dict(tokenTypes=["class","parameter"],tokenModifiers=["readonly"]),full=dict(delta=True),range=True)
        if mode == "reject-presentation":
            capabilities["semanticTokensProvider"] = dict(legend=dict(tokenTypes=["class"], tokenModifiers=[]), full=True)
            capabilities["diagnosticProvider"] = dict(interFileDependencies=False, workspaceDiagnostics=False)
        if mode == "pull":
            capabilities["diagnosticProvider"] = dict(identifier="test", interFileDependencies=True, workspaceDiagnostics=True)
        if mode in ("navigation", "delay", "warning", "invalid-hover", "declined", "cancelled-hover"):
            capabilities.update(hoverProvider=True, definitionProvider={"workDoneProgress": True})
        if mode.startswith("format"):
            capabilities.update(documentFormattingProvider=True, documentRangeFormattingProvider={},
                                documentOnTypeFormattingProvider={"firstTriggerCharacter":"}"})
        if mode.startswith("actions"):
            capabilities.update(codeActionProvider=dict(resolveProvider=True))
        if mode == "rename":
            capabilities.update(renameProvider=dict(prepareProvider=True))
        if mode in ("symbols", "indexing"):
            capabilities.update(referencesProvider=True, typeDefinitionProvider=True, documentHighlightProvider=True, documentSymbolProvider=True,
                                workspaceSymbolProvider=dict(resolveProvider=True))
        if mode in ("complete", "lifecycle", "typing"):
            capabilities.update(completionProvider=dict(resolveProvider=mode != "typing", triggerCharacters=["."]),
                                signatureHelpProvider=dict(triggerCharacters=["(", ","]))
        if mode in ("native", "fallback", "stub"):
            capabilities["definitionProvider"] = True
            capabilities["implementationProvider"] = {"workDoneProgress": True} if mode == "native" else True
        send(id=packet["id"], result=dict(capabilities=capabilities))
    elif mode == "detached" and method == "workspace/didChangeConfiguration":
        send(id="files", method="workspace/configuration", params=dict(items=[dict(section="rust-analyzer")]))
    elif mode == "detached" and method == "rust-analyzer/reloadWorkspace":
        assert [os.path.basename(path) for path in files] == ["first.rs", "second.rs"]
        send(id=packet["id"], result=None)
    elif method == "initialized" and mode == "warning":
        send(method="window/showMessage", params=dict(type=2, message="private warning"))
    elif method == "initialized" and mode == "refresh":
        for name in ("diagnostic", "semanticTokens", "inlayHint", "invalid"):
            send(id=name, method=f"workspace/{name}/refresh")
    elif method in ("textDocument/didOpen", "textDocument/didChange"):
        doc = params["textDocument"]
        if mode == "typing" and pending_replies:
            request, result = pending_replies.popitem()
            send(id=request, result=result)
        start = dict(line=0, character=0)
        end = dict(line=0, character=1)
        item = dict(message=mode, severity=1, code=42, range=dict(start=start, end=end))
        if mode in ("pull", "reject-presentation"):
            continue
        if mode == "project":
            send(method="textDocument/publishDiagnostics",params=dict(uri=doc["uri"].rsplit("/",1)[0]+"/other.py", diagnostics=[dict(item, severity=4, tags=[1])]))
        if mode.startswith("actions"):
            item["data"] = {"opaque": 88}
        for delta in (0, -1):
            send(method="textDocument/publishDiagnostics",
                 params=dict(uri=doc["uri"], version=doc["version"] + delta,
                             diagnostics=[item] if not delta else []))
    elif method == "textDocument/inlayHint":
        if mode == "reject-hints" and "text" not in doc:
            send(id=packet["id"], error=dict(code=-32603, message="Cannot compute updated hints"))
            continue
        if mode == "long-hint":
            parts = [dict(value=v) for v in [": ", "tuple", "["] + ["Literal[123], "] * 30 + ["]"]]
            send(id=packet["id"], result=[dict(position=dict(line=0, character=5), kind=1, label=parts)])
            continue
        line_number = params["range"]["start"]["line"]
        send(id=packet["id"], result=[dict(position=dict(line=line_number,character=5),kind=1,label=[dict(value=": "),dict(value="int")],data={"key":42}),dict(position=dict(line=line_number,character=8),kind=2,label="n:",paddingRight=True)])
    elif method == "inlayHint/resolve":
        assert params["data"]["key"]==42
        params["label"][1].update(tooltip="Integer",location=dict(uri=doc["uri"],range=item["range"]))
        pos=params["position"]
        params["textEdits"]=[dict(range=dict(start=pos,end=pos),newText=": int")]
        send(id=packet["id"],result=params)
    elif mode == "reject-presentation" and method in (
        "textDocument/semanticTokens/full", "textDocument/diagnostic"
    ) and "text" not in doc:
        send(id=packet["id"], error=dict(code=-32603, message="Cannot refresh presentation"))
    elif method == "textDocument/semanticTokens/full":
        send(id=packet["id"],result=dict(resultId="original",data=[0,0,1,0,0]))
    elif method == "textDocument/semanticTokens/range":
        send(id=packet["id"],result=dict(data=[params["range"]["start"]["line"],0,1,1,0]))
    elif method == "textDocument/semanticTokens/full/delta":
        assert params["previousResultId"]=="original"
        send(id=packet["id"],result=dict(edits=[dict(start=77,deleteCount=1)]))
    elif method == "workspace/diagnostic":
        other = doc["uri"].rsplit("/",1)[0]+"/closed.py"
        send(method="$/progress",params=dict(token=params["partialResultToken"],value=dict(items=[dict(uri=other,kind="full",items=[item],resultId="C")])))
        send(id=packet["id"],result=dict(items=[dict(uri=doc["uri"],kind="full",items=[])]))
    elif method == "textDocument/diagnostic":
        if params.get("previousResultId") == "A":
            send(id=packet["id"], result=dict(kind="unchanged", resultId="B"))
        else:
            other = doc["uri"].rsplit("/",1)[0]+"/related.py"
            send(id=packet["id"], result=dict(kind="full", resultId="A",items=[item],
                 relatedDocuments={other:dict(kind="full",items=[item])}))
    elif method in ("textDocument/formatting","textDocument/rangeFormatting"):
        if mode == "formatSlow":
            for _ in range(500):
                if os.path.exists("release-format"):
                    break
                time.sleep(.01)
        span = params.get("range",dict(start=start,end=dict(line=0,character=5)))
        if mode == "formatInvalid":
            span = dict(start=start, end=dict(line=99, character=0))
        if mode == "formatOutside":
            span = dict(start=start, end=end)
        send(id=packet["id"],result=None if mode == "formatNull" else [dict(range=span,newText="ALPHA")])
    elif method == "textDocument/codeAction":
        if params["context"].get("only") == ["source.organizeImports"]:
            change = dict(range=dict(start=start,end=start),newText="import os\n")
            send(id=packet["id"], result=[dict(title="Organize",kind="source.organizeImports",
                edit=dict(changes={doc["uri"]: [change]}))])
            continue
        diagnostic = params["context"]["diagnostics"][0]
        assert diagnostic["data"]["opaque"] == 88 and diagnostic["code"] == 42
        if mode == "actionsEmpty":
            send(id=packet["id"], result=[])
            continue
        if mode == "actionsDelayed":
            pending_replies[packet["id"]] = [dict(title="Late fix", kind="quickfix", data=91)]
            continue
        if mode in ("actionsDisabled", "actionsIgnore", "actionsMixed"):
            actions = [
                dict(title="Unavailable", kind="quickfix", disabled=dict(reason="Disabled")),
                dict(title="Extract", kind="refactor.extract"),
            ]
            if mode != "actionsDisabled":
                actions.extend(dict(title=title, kind="quickfix", data=91) for title in (
                    "Ignore 'invalid-argument-type' for this line",
                    "Add `# pyright: ignore[reportArgumentType]`",
                    "Ruff (F401): Disable for this line",
                ))
            if mode == "actionsMixed":
                actions.append(dict(title="Add import", kind="quickfix.import", data=91))
            send(id=packet["id"], result=actions)
            continue
        send(id=packet["id"], result=[dict(title="Command", command="unsupported"),
             dict(title="Fix", kind="quickfix", isPreferred=True, data=91)])
    elif method == "codeAction/resolve":
        assert params["data"] == 91
        params["edit"] = dict(changes={doc["uri"]: [dict(range=dict(start=start, end=end), newText="A")]})
        send(id=packet["id"], result=params)
    elif method in ("textDocument/prepareRename", "textDocument/rename"):
        span = dict(start=start, end=dict(line=0, character=5))
        if method.endswith("prepareRename"):
            send(id=packet["id"], result=dict(range=span, placeholder="alpha"))
        else:
            change = dict(range=span, newText=params["newName"])
            send(id=packet["id"], result=dict(changes={doc["uri"]: [change]}))
    elif method == "textDocument/references":
        here = params["textDocument"]["uri"]
        other = here.rsplit("/", 1)[0] + "/other.py"
        def ref(uri, col):
            return dict(uri=uri, range=dict(start=dict(line=0, character=col),
                                            end=dict(line=0, character=col+5)))
        rows = [ref(other, 6), ref(other, 0), ref(other, 6)]
        if params["context"]["includeDeclaration"]:
            rows.append(ref(here, 0))
        send(id=packet["id"], result=rows)
    elif method == "workspace/symbol":
        send(id=packet["id"], result=[dict(name=params["query"], kind=12, data=91,
                                            location=dict(uri=doc["uri"]))])
    elif method == "workspaceSymbol/resolve":
        assert params["data"] == 91
        params["location"]["range"] = dict(start=start, end=end)
        send(id=packet["id"], result=params)
    elif method == "textDocument/documentSymbol" and mode == "indexing":
        send(id=packet["id"], result=None)
        mode = "symbols"
    elif method == "textDocument/documentSymbol":
        span = dict(start=start, end=dict(line=0, character=5))
        send(id=packet["id"], result=[dict(name="alpha", kind=12, range=span, selectionRange=span)])
    elif method == "textDocument/typeDefinition":
        send(id=packet["id"], result=dict(uri=params["textDocument"]["uri"], range=dict(start=start, end=end)))
    elif method == "textDocument/documentHighlight":
        send(id=packet["id"], result=[dict(range=dict(start=start, end=end), kind=3)])
    elif method == "textDocument/completion" and mode == "typing":
        end = params["position"]
        start = dict(line=end["line"], character=6)
        items = [dict(label=name, textEdit=dict(range=dict(start=start, end=end), newText=name))
                 for name in ("alphabetical", "alpine", "atom")]
        result = dict(items=items, isIncomplete=True)
        if end["character"] in (8, 13):  # Wait for the next edit to "al" or "alphabe".
            pending_replies[packet["id"]] = result
        else:
            send(id=packet["id"], result=result)
    elif method == "textDocument/completion":
        item = dict(label="alpha", kind=3, data={"opaque": [None, 42]}, extension=True)
        if mode == "lifecycle" and params["context"]["triggerKind"] != 1:
            item["waitForCancel"] = True
        if params["context"]["triggerKind"] == 2:
            assert params["context"]["triggerCharacter"] == "."
            send(id=packet["id"], result=dict(items=[item], isIncomplete=True))
        else:
            send(id=packet["id"], result=[item])
    elif method == "completionItem/resolve":
        assert params["data"] == {"opaque": [None, 42]} and params["extension"]
        point = dict(line=0, character=0)
        edit = dict(range=dict(start=point, end=point), newText="import example\n")
        result = dict(documentation="Example", additionalTextEdits=[edit])
        if params.get("waitForCancel"):
            pending_replies[packet["id"]] = result
        else:
            if mode == "complete":
                time.sleep(0.12)
            send(id=packet["id"], result=result)
    elif method == "$/cancelRequest" and params["id"] in pending_replies:
        send(id=params["id"], result=pending_replies.pop(params["id"]))
    elif method == "textDocument/signatureHelp" and mode == "typing":
        send(id=packet["id"], result=dict(signatures=[dict(label="alpha(one)"),
             dict(label="alpha(one, two)")], activeParameter=0))
    elif method == "textDocument/signatureHelp":
        send(id=packet["id"], result=dict(signatures=[dict(label="alpha(one, two)",
             parameters=[dict(label="one"), dict(label=[11, 14])])], activeParameter=1))
    elif method == "textDocument/hover" and mode == "invalid-hover":
        send(id=packet["id"], result=42)
    elif method == "textDocument/hover" and mode == "cancelled-hover":
        send(id=packet["id"], error=dict(code=-32801, message="Content modified"))
    elif method == "textDocument/hover" and mode == "declined":
        send(id=packet["id"], error=dict(code=-32603, message="private source"))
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
