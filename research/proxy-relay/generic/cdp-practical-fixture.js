if (role === "B" || role === "C") {
  for (const child of main.children) child.hidden = true;
  const form = document.createElement("form");
  main.append(form);
  let query = "", seat = "", cabin = "", transfer = false;
  if (role === "C") clicks = 3;
  function advance(event) {
    clicks++;
    push("count", event);
    paint();
  }
  function paint() {
    const marker = document.createElement("div");
    const label = ["Search catalog", "Find item", "Open item details", "Seat number",
      "Choose cabin", "Include transfer", "Submit request with Return", "Request saved"][clicks];
    const control = document.createElement(["input", "button", "a", "input", "button", "input", "button", "output"][clicks]);
    control.setAttribute("aria-label", label);
    control.textContent = label;
    Object.assign(marker.style, {
      position: "fixed", left: [18, 62, 25, 65, 20, 65, 20, 65][clicks] + "%",
      top: [23, 36, 68, 25, 43, 55, 65, 77][clicks] + "%",
      background: ["#e018a6", "#18be4c", "#187ae8", "#f58e1b", "#6827b8", "#18aeb2", "#b83240", "#758e15"][clicks],
      width: "168px", height: "68px", display: "grid", placeItems: "center", zIndex: 10,
    });
    control.style.maxWidth = "120px";
    control.autocomplete = "off";
    form.onsubmit = null;
    if (clicks === 0 || clicks === 3) {
      control.addEventListener("input", event => {
        if (control.value !== "7") return;
        if (clicks === 0) query = control.value;
        else seat = control.value;
        advance(event);
      });
    } else if (clicks === 1) {
      form.onsubmit = event => { event.preventDefault(); if (query === "7") advance(event); };
    } else if (clicks === 2) {
      control.href = "?role=C#item-7";
    } else if (clicks === 4) {
      control.type = "button";
      const select = document.createElement("select");
      select.setAttribute("aria-label", "Cabin");
      select.style.position = "absolute";
      select.style.top = "100%";
      select.add(new Option("One", "one"));
      select.add(new Option("Two", "two"));
      select.addEventListener("change", event => {
        if (select.value !== "two") return;
        cabin = select.value;
        advance(event);
      });
      marker.append(control, select);
    } else if (clicks === 5) {
      control.type = "checkbox";
      control.addEventListener("change", event => {
        if (control.checked) { transfer = true; advance(event); }
      });
    } else if (clicks === 6) {
      control.type = "button";
      control.addEventListener("keydown", event => {
        if (event.key === "Enter") form.requestSubmit();
      });
      form.onsubmit = event => {
        event.preventDefault();
        if (seat !== "7" || cabin !== "two" || !transfer) return;
        submissions++;
        push("submit", event);
        advance(event);
      };
    }
    if (!control.parentNode) marker.append(control);
    form.replaceChildren(marker);
  }
  if (role === "C") push("count");
  paint();
}
