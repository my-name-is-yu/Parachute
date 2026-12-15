if (role === "B") {
  const token = String(100000 + Math.floor(Math.random() * 900000));
  main.innerHTML = `<h1>Inventory intake</h1>
    <form><label>Shipment weight <input id="weight" type="text" autocomplete="off"></label>
    <button type="submit">Register shipment</button></form><section></section>`;
  const form = main.querySelector("form"), section = main.querySelector("section");
  const weight = main.querySelector("input");
  let registered = 0, accepted = 0, model = "";
  function record(kind) {
    fetch(location.pathname + "/event", {method: "POST", keepalive: true,
      body: JSON.stringify({kind, role, registered, accepted, model, token, shipment: weight.value === "172"})});
  }
  weight.addEventListener("input", () => {
    model = weight.value === "172" ? "expected" : "other";
    record("weight-model");
  });
  form.addEventListener("submit", event => {
    event.preventDefault();
    registered++;
    const button = document.createElement("button");
    button.textContent = "Accept " + token;
    button.onclick = () => { accepted++; record("shipment-accepted"); };
    section.replaceChildren(button);
    record("shipment-registered");
  });
  record("holdout-ready");
  let previous = weight.value;
  setInterval(() => {
    if (previous !== weight.value) {
      previous = weight.value;
      record("weight-state");
    }
  }, 60);
}
