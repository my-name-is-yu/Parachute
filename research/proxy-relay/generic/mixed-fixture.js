if (role === "B") {
  for (const child of main.children) child.hidden = true;
  const stages = [
    ["button", "Review itinerary", 0.18, 0.23, "#e018a6"],
    ["a", "Open fare details", 0.65, 0.36, "#18be4c"],
    ["button", "Save draft", 0.27, 0.68, "#187ae8"],
    ["output", "Draft saved", 0.69, 0.77, "#f58e1b"],
  ];
  function show() {
    const [tag, label, x, y, color] = stages[clicks];
    const control = document.createElement(tag);
    if (tag === "a") control.href = "#fare-details";
    control.textContent = label;
    Object.assign(control.style, {
      position: "fixed", left: `${100 * x}%`, top: `${100 * y}%`, background: color,
      width: "108px", height: "56px", zIndex: "10", border: "none", color: "black",
    });
    if (tag !== "output") control.addEventListener("click", event => {
      event.preventDefault();
      control.remove();
      clicks++;
      push("count", event);
      show();
    });
    main.append(control);
  }
  show();
}
