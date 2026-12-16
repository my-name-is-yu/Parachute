if (role === "B") {
  const button = element("click");
  for (const child of main.children) {
    if (child !== button && child.id !== "clock") child.hidden = true;
  }
  const stages = [
    [0.18, 0.23, "#e018a6"],
    [0.65, 0.36, "#18be4c"],
    [0.27, 0.68, "#187ae8"],
    [0.69, 0.77, "#f58e1b"],
  ];
  const showStep = () => {
    const [x, y, background] = stages[Math.min(clicks, stages.length - 1)];
    Object.assign(button.style, {
      position: "fixed", left: `${100 * x}%`, top: `${100 * y}%`, background,
      width: "108px", height: "56px", zIndex: "10", border: "none", color: "black",
    });
    if (clicks === 3) button.textContent = "Done";
  };
  button.addEventListener("click", showStep);
  showStep();
}
