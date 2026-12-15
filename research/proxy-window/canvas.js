if (role === "B") {
  const anchor = element("click");
  const canvas = document.createElement("canvas");
  canvas.width = 130;
  canvas.height = 36;
  canvas.style.cssText = "position:absolute;pointer-events:auto;z-index:1";
  canvas.style.left = (anchor.offsetLeft + anchor.offsetWidth / 2 - 65) + "px";
  canvas.style.top = (anchor.offsetTop + anchor.offsetHeight / 2 + 24) + "px";
  document.body.append(canvas);
  const drop = document.createElement("div");
  drop.style.cssText = "position:absolute;width:22px;height:36px;z-index:2;background:#ccc";
  drop.style.left = (anchor.offsetLeft + anchor.offsetWidth / 2 + 27) + "px";
  drop.style.top = canvas.style.top;
  document.body.append(drop);
  canvas.draggable = true;
  canvas.addEventListener("dragstart", event => {
    event.dataTransfer.setData("text/plain", "synthetic");
    push("canvas-dragstart", event);
  });
  drop.addEventListener("dragover", event => event.preventDefault());
  drop.addEventListener("drop", event => {
    event.preventDefault();
    if (event.dataTransfer.getData("text/plain") === "synthetic") push("canvas-drop", event);
  });
  canvas.getContext("2d").fillRect(0, 0, 130, 36);
  for (const type of ["click", "dblclick", "contextmenu", "pointerdown", "pointerup", "pointermove", "wheel"]) {
    canvas.addEventListener(type, event => {
      if (type === "contextmenu" || type === "wheel") event.preventDefault();
      push("canvas-" + type, event);
    }, {passive: false});
  }
}
