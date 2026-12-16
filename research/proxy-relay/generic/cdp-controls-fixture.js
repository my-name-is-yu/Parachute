if (role === "B") {
  for (const child of main.children) child.hidden = true;
  const panel = document.createElement("form");
  main.append(panel);
  let selected = false, pasted = false, undone = false;
  const proceed = event => {
    clicks++;
    push("count", event);
    paint();
  };
  function paint() {
    const names = ["Editing shortcuts", "Select two", "Accept alert and cancel confirm", "Complete"];
    const tags = ["input", "select", "input", "output"];
    const marker = document.createElement("div");
    const control = document.createElement(tags[clicks]);
    control.id = "task-control";
    control.setAttribute("aria-label", names[clicks]);
    Object.assign(marker.style, {
      position: "fixed", left: [18, 65, 27, 69][clicks] + "%", top: [23, 36, 68, 77][clicks] + "%",
      background: ["#e018a6", "#18be4c", "#187ae8", "#f58e1b"][clicks],
      width: "168px", height: "68px", display: "grid", placeItems: "center", zIndex: 10,
    });
    if (clicks === 0) {
      control.value = "4";
      control.autocomplete = "off";
      control.addEventListener("select", () => { selected ||= control.selectionStart === 0 && control.selectionEnd === 1; });
      control.addEventListener("input", event => {
        pasted ||= event.inputType === "insertFromPaste" && control.value === "74";
        undone ||= event.inputType === "historyUndo" && control.value === "7";
        if (pasted) push("paste-verified", event);
        if (undone) push("undo-verified", event);
      });
      panel.onsubmit = event => {
        event.preventDefault();
        if (selected && pasted && undone && control.value === "7") proceed(event);
      };
    } else if (clicks === 1) {
      const before = document.createElement("button");
      before.type = "button";
      before.textContent = "Select option";
      marker.append(before);
      marker.style.display = "flex";
      marker.style.justifyContent = "center";
      control.style.position = "absolute";
      control.style.top = "100%";
      control.add(new Option("One", "one"));
      control.add(new Option("Two", "two"));
      control.addEventListener("change", event => { if (control.value === "two") proceed(event); });
    } else if (clicks === 2) {
      control.type = "radio";
      control.addEventListener("change", event => {
        if (!control.checked) return;
        push("radio-verified", event);
        alert("Accept this alert");
        if (!confirm("Cancel this confirmation")) proceed(event);
      });
    } else control.textContent = "Complete";
    control.style.maxWidth = "110px";
    marker.append(control);
    panel.replaceChildren(marker);
  }
  paint();
}
