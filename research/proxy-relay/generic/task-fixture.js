if (role === "B") {
  for (const child of main.children) child.hidden = true;
  const task = TASK_NAME;
  const search = task === "catalog";
  const stages = search
    ? [["text", "Catalog item number"], ["submit", "Search catalog"], ["link", "Open item details"], ["done", "Item details open"]]
    : [["checkbox", "Include train transfer"], ["text", "Seat number"], ["submit", "Save travel request"], ["done", "Request saved"]];
  const panel = document.createElement("form");
  main.append(panel);
  const paint = () => {
    const [kind, name] = stages[clicks];
    const control = document.createElement({text: "input", submit: "button", link: "a", checkbox: "input", done: "output"}[kind]);
    const marker = document.createElement("label");
    marker.htmlFor = "task-control";
    marker.textContent = name;
    control.id = marker.htmlFor;
    control.setAttribute("aria-label", name);
    control.textContent = name;
    Object.assign(marker.style, {
      position: "fixed", left: [18, 65, 27, 69][clicks] + "%", top: [23, 36, 68, 77][clicks] + "%",
      background: ["#e018a6", "#18be4c", "#187ae8", "#f58e1b"][clicks],
      width: "168px", height: "68px", zIndex: "10", display: "grid", placeItems: "center",
    });
    Object.assign(control.style, {margin: "0", width: "80px", fontSize: "12px"});
    if (kind === "checkbox") {
      control.type = "checkbox";
      control.style.width = "auto";
      control.style.transform = "scale(1.5)";
    }
    if (kind === "link") control.href = "#item-7";
    if (kind === "text") control.value = "4";
    const proceed = event => {
      clicks++;
      push("count", event);
      paint();
    };
    if (kind === "text") control.addEventListener("input", event => {
      if (control.value === "7") proceed(event);
    });
    if (kind === "checkbox") control.addEventListener("change", event => {
      if (control.checked) proceed(event);
    });
    if (kind === "submit") panel.onsubmit = event => {
      event.preventDefault();
      proceed(event);
    };
    if (kind === "link") control.addEventListener("click", proceed);
    panel.replaceChildren(marker, control);
    Object.assign(control.style, {position: "fixed", left: marker.style.left, top: marker.style.top,
      marginLeft: kind === "checkbox" ? "76px" : "44px", marginTop: "23px", zIndex: "11"});
  };
  paint();
}
