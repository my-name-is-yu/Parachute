import argparse
from contextlib import ExitStack
import json
from pathlib import Path
import subprocess as sp
import time

from apps import (WORK, child, chrome, cmd, focus, input_command, input_source, move_human,
                  now, on_display, page, place, post, retry, rows, state, text_state, textedit, wait)


def invoke(mode, op, target, front, payload="", xy=(100,100)):
    t = now()
    r = sp.run([*input_command(mode,op,target,front,*xy),payload],capture_output=True,text=True,timeout=5)
    return {"op":op,"status":r.returncode,"observation":r.stdout.strip(),"t":t}


def all_windows(b):
    r = cmd("windows","all",b["pid"])
    r.check_returncode()
    return json.loads(r.stdout)["windows"]


def panel_controls(b):
    r = cmd("windows","panel",b["pid"],b["title"])
    return json.loads(r.stdout) if not r.returncode else []


def open_save(b, front, text, mode, ready):
    posts = []
    if text:
        xy = text_state(b).get("xy")
        if xy:
            posts.append(post(mode,"field",b,front,xy[0]-b["box"]["X"]+20,xy[1]-b["box"]["Y"]+12))
    else:
        posts += [post(mode,"field",b,front,100,ready["inset"]+175),post(mode,"text",b,front)]
    old = {w["wid"] for w in all_windows(b)}
    posts.append(post(mode,"save",b,front))
    time.sleep(.65)
    return old, posts


def save_round(out, a, b, text, mode, ready, prepared=None, button_only=False):
    front = a if mode else b
    old, posts = prepared if prepared else open_save(b,front,text,mode,ready)
    candidates = [w for w in all_windows(b) if w["wid"] not in old and w["layer"]==0 and
                  (w["pid"]==b["pid"] or "openandsavepanel" in w["owner"].lower().replace(" ",""))]
    proxies = [w for w in candidates if w["pid"]==b["pid"] and w["title"] in ("Save","Save As")]
    panels = [w for w in candidates if w["title"] in ("Save","Save As") and
              (w["pid"]!=b["pid"] and any(w["box"]==p["box"] for p in proxies) if mode else w in proxies)]
    target = panels[0] if len(panels)==1 else None
    controls = panel_controls(b)
    before_sheets = state(b["pid"])["sheets"]
    name = "parachute" + str(now()//1000)
    states = []
    if target:
        def point(role,title=None):
            box = target["box"]
            options = [(x-box["X"],y-box["Y"]) for c in controls if c["role"]==role and
                       (title is None or title==c["title"]) for x,y in [c["xy"]] if
                       box["X"]<=x<box["X"]+box["Width"] and box["Y"]<=y<box["Y"]+box["Height"]]
            return options[0] if len(options)==1 else None
        field = point("AXTextField")
        if not field:
            box=target["box"]
            ranked=sorted((c["xy"][1],c["xy"][0]) for c in controls if c["role"]=="AXTextField"
                          and box["X"]<=c["xy"][0]<box["X"]+box["Width"]
                          and box["Y"]<=c["xy"][1]<box["Y"]+box["Height"])
            if ranked:
                y,x=ranked[0]
                field=(x-box["X"],y-box["Y"])
        if field and not button_only:
            posts.append(invoke(mode,"field",target,front,xy=field))
        if button_only and field:
            x,y=field[0]+target["box"]["X"],field[1]+target["box"]["Y"]
            for pid in (target["pid"],b["pid"]):
                r=cmd("windows","panel-name",pid,b["title"] if pid==b["pid"] else "",x,y,name)
                posts.append({"op":"name-ax","pid":pid,"status":r.returncode,"observation":r.stdout.strip()})
                if not r.returncode:
                    break
            else:
                posts.append(invoke(mode,"field",target,front,xy=field))
                posts.append(invoke(3,"select",target,front))
                posts.append(invoke(3,"combo",target,front,"cmd+shift+left"))
                posts.append(invoke(3,"ascii",target,front,name))
        elif not button_only:
            posts.append(invoke(mode,"select",target,front))
            posts.append(invoke(mode,"ascii",target,front,name))
        states = panel_controls(b)
        if not button_only:
            posts.append(invoke(mode,"return",target,front))
        time.sleep(.2)
        button = point("AXButton","Save")
        if button and any(w["wid"]==target["wid"] for w in all_windows(b)):
            posts.append(invoke(mode,"click",target,front,xy=button))
    roots = [out/"saved"]
    if text:
        roots += [Path.home()/p for p in ("Documents","Desktop","Downloads",
                  "Library/Containers/com.apple.TextEdit/Data/Documents")]
    deadline = time.monotonic()+1.5
    wrote = False
    exact_name = False
    while time.monotonic()<deadline and not wrote:
        for root in roots:
            for p in root.glob("*"+name+".*"):
                if p.is_file() and p.stat().st_size<1000000:
                    if text:
                        data=sp.run(["textutil","-convert","txt","-stdout",str(p)],
                                    capture_output=True,text=True,timeout=3)
                        verified=data.returncode==0 and "agent" in data.stdout.casefold()
                    else:
                        verified="Parachute Lab B" in p.read_text(errors="replace")
                    if verified:
                        wrote=True
                        exact_name=p.name.startswith(name+".")
                        if root!=out/"saved":
                            p.rename(out/"saved"/p.name)
        if not wrote:
            time.sleep(.1)
    return {"panels":candidates,"target":target,"syntheticName":name,"beforeSheets":before_sheets,"sheets":state(b["pid"])["sheets"],
            "ownerExecutable":sp.run(["ps","-p",str(target["pid"]),"-o","comm="],
             capture_output=True,text=True).stdout.strip() if target else None,
            "controlBefore":controls,"controlAfterName":states,"posts":posts,"wrote":wrote,"exactName":exact_name}


def fresh_text(b, display):
    focus(b)
    before={w["wid"] for w in state(b["pid"])["windows"]}
    new = post(0,"new",b,b)
    try:
        doc = retry(lambda:next((w for w in state(b["pid"])["windows"]
                                 if w["wid"] not in before and w["title"].startswith("Untitled")),None))
    except RuntimeError as error:
        raise RuntimeError(f"TextEdit new document not found after status {new['status']}") from error
    doc = place(doc,display)
    xy=text_state(doc).get("xy")
    if xy:
        post(0,"field",doc,doc,xy[0]-doc["box"]["X"]+20,xy[1]-doc["box"]["Y"]+12)
    post(0,"text",doc,doc)
    if not text_state(doc).get("hasAgent"):
        raise RuntimeError("synthetic unsaved TextEdit document could not be seeded")
    return doc


def composition(out, mode, a, b, ready, text):
    original = input_source("state")
    try:
        select = input_source("japanese")
        time.sleep(.75)
        posts = [post(0,"compose",a,a)]
        time.sleep(.25)
        baseline = rows(out/"A.jsonl")
        if not any(e["kind"]=="compositionupdate" and e["japanese"] for e in baseline):
            # Do not send B events if the human composition was not established.
            return {"setup":"A did not start Kotoeri composition","select":select,"posts":posts}
        if text:
            xy = text_state(b).get("xy")
            if xy:
                posts.append(post(mode,"field",b,a,xy[0]-b["box"]["X"]+20,xy[1]-b["box"]["Y"]+12))
        else:
            posts.append(post(mode,"field",b,a,100,ready["inset"]+175))
        posts.append(post(mode,"unicode",b,a))
        time.sleep(.25)
        intact = not any(e["kind"] in ("compositionend","blur") for e in rows(out/"A.jsonl")[len(baseline):])
        posts.append(post(0,"return",a,a))
        time.sleep(.25)
        return {"aMarked":True,"aIntact":intact,"aConfirmed":any(e["kind"]=="compositionend" and e["japanese"] for e in rows(out/"A.jsonl")),
                "bJapanese":text_state(b).get("hasJapanese",False) if text else
                any(e.get("modelJapanese") for e in rows(out/"B.jsonl")),"posts":posts}
    finally:
        record=input_source("restore",original["current"],int(original["parent"]),int(original["palette"]))
        (out/"ime-restored.json").write_text(json.dumps(record)+"\n")


def trial(out, display, variant):
    text = variant.endswith("text")
    with page(out) as url, ExitStack() as stack:
        if text:
            b = place(stack.enter_context(textedit(out)),display)
            ready = {}
            if variant.startswith("save"):
                b = fresh_text(b,display)
        else:
            b, ready = chrome(stack,out,"B",url)
            b = place(b,display)
        if variant=="precreate":
            focus(b)
            post(0,"new",b,b)
            retry(lambda:any(w["title"]=="New Tab" for w in state(b["pid"])["windows"]))
        a,_ = chrome(stack,out,"A",url)
        a=move_human(a)
        service_control=variant.startswith("save-service-front-")
        front_control=variant.startswith("save-front-") or service_control
        prepared=None
        if variant.startswith("save-prepared-") or service_control:
            focus(b)
            prepared=open_save(b,b,text,0,ready)
        focus(b if front_control else a)
        if variant.startswith("unicode"):
            return composition(out,2 if "pid" in variant else 4,a,b,ready,text)
        before=state(a["pid"])
        old_new={w["wid"] for w in state(b["pid"])["windows"] if w["title"]=="New Tab"}
        # AX on the currently foreground human Chrome is read-only.
        monitor=stack.enter_context(child(out/"focus.jsonl","windows","watch",a["pid"],b["pid"],a["wid"],int(variant=="restore")))
        wait(out/"focus.jsonl","ready",monitor)
        with (out/"human-post.log").open("w") as log:
            writer=None if front_control else sp.Popen(input_command(0,"human",a,a),stdout=log,stderr=log)
            try:
                time.sleep(.65)
                start=now()
                if variant.startswith("save"):
                    result=save_round(out,b if service_control else a,b,text,
                                      0 if front_control and not service_control else 4,ready,prepared,
                                      button_only=variant.startswith("save-button-"))
                elif variant=="menu":
                    r=cmd("windows","menu-new",b["pid"])
                    result={"status":r.returncode}
                elif variant=="precreate":
                    newtab=next(w for w in state(b["pid"])["windows"] if w["wid"] in old_new)
                    target=post(3,"location",newtab,a)
                    typed=post(3,"text",newtab,a)
                    observed=cmd("windows","focused-value",b["pid"])
                    result={"shortcut":target,"textPost":typed,
                            "result":json.loads(observed.stdout) if observed.stdout else {},
                            "reused":newtab["wid"],"onDisplay":on_display(newtab,display)}
                elif variant=="warm-document":
                    posts=[post(4,"field",b,a,100,ready["inset"]+175), post(4,"text",b,a),
                           post(4,"undo",b,a)]
                    events=rows(out/"B.jsonl")
                    result={"posts":posts,"typed":any(e.get("modelAgent") for e in events),
                            "undo":any(e.get("undo") and e.get("length")==0 for e in events),
                            "reused":b["wid"],"onDisplay":on_display(b,display)}
                else:
                    # mode 3 has neither synthetic active record nor primer; PID/window targeting stays.
                    command_mode={"no-focus":3,"window-key":7}.get(variant)
                    result={"shortcut":post(4,"new",b,a) if command_mode is None else invoke(command_mode,"new",b,a)}
            finally:
                if writer:
                    writer.wait(timeout=8)
        after=state(a["pid"])
        ar=rows(out/"A.jsonl")
        typing=[r for r in ar if r["kind"]=="input"]
        events=rows(out/"focus.jsonl")
        return result | {"aReceived":len(typing),"aExact":len(typing)==48 and
                         [r["length"] for r in typing if r["prefix"]]==list(range(1,49)),
                         "aBlur":[r["t"] for r in ar if r["kind"]=="blur" and r["t"]>=start],
                         "before":{k:before[k] for k in ("front","focus","pointer")},
                         "after":{k:after[k] for k in ("front","focus","pointer")},
                         "new":[w | {"onDisplay":on_display(w,display)} for w in state(b["pid"])["windows"]
                                if w["title"]=="New Tab" and w["wid"] not in old_new],
                         "bActivation":[r for r in events if r.get("pid")==b["pid"] and r["t"]>=start],
                         "start":start}


def main():
    p=argparse.ArgumentParser()
    p.add_argument("out",type=Path)
    p.add_argument("variant",choices=("save-chrome","save-text","save-front-chrome","save-front-text",
        "save-prepared-chrome","save-prepared-text",
        "save-service-front-chrome","save-service-front-text",
        "save-button-chrome","save-button-text",
        "baseline","no-focus","window-key","restore","menu","precreate","warm-document","unicode-chrome","unicode-text",
        "unicode-pid-chrome","unicode-pid-text"))
    p.add_argument("--isolated-synthetic-vm",action="store_true",required=True)
    p.add_argument("--reps",type=int,choices=range(1,7),default=3)
    args=p.parse_args()
    args.out.mkdir()
    with child(args.out/"display.jsonl","display",200) as proc:
        display=wait(args.out/"display.jsonl","virtual",proc)
        for i in range(args.reps):
            out=args.out/f"rep-{i+1}"
            out.mkdir()
            (out/"saved").mkdir()
            try:
                result=trial(out,display,args.variant)
            except (RuntimeError,sp.SubprocessError) as e:
                result={"error":str(e)}
            (out/"result.json").write_text(json.dumps(result,indent=2)+"\n")
            print(args.variant,out.name,{k:result[k] for k in ("error","setup","wrote","aExact","aBlur","bActivation",
                  "status","bJapanese","aIntact") if k in result},flush=True)


if __name__=="__main__":
    main()
