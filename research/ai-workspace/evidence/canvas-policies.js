if (role === "B") {
  const canvas = document.createElement("canvas");
  canvas.width = 300;
  canvas.height = 100;
  canvas.style.cssText = "position:fixed;top:275px;left:32px;background:green";
  document.body.append(canvas);
  const ink = canvas.getContext("2d");
  let down = false, byDown = 0, byButtons = 0;
  for (const kind of ["mousedown", "mousemove", "mouseup", "click"]) {
    canvas.addEventListener(kind, event => {
      if (kind === "mousedown" && event.button === 0) down = true;
      if (kind === "mousemove") {
        if (down) {
          ink.fillStyle = "white";
          ink.fillRect(event.offsetX, event.offsetY, 3, 3);
          byDown++;
        }
        if (event.buttons & 1) {
          ink.fillStyle = "black";
          ink.fillRect(event.offsetX, event.offsetY + 15, 3, 3);
          byButtons++;
        }
      }
      if (kind === "mouseup" && event.button === 0) down = false;
      fetch("/trial/event", {method: "POST", body: JSON.stringify({
        role: "B", kind: "canvas-" + kind, buttons: event.buttons, metaKey: event.metaKey,
        byDown, byButtons, x: event.offsetX, y: event.offsetY
      })});
    });
  }
}
