if (role === "B") {
  const code = String(Math.floor(10000 + 90000 * Math.random()));
  main.innerHTML = `<h1>Community room reservation</h1>
    <form><label>Reservation alias <input autocomplete="off"></label>
    <button>Preview reservation</button></form><article></article>`;
  const form = main.querySelector("form");
  const field = form.querySelector("input");
  const preview = main.querySelector("article");
  let model = "";
  const record = kind => fetch("/trial/event", {method: "POST", keepalive: true,
    body: JSON.stringify({role, kind, code, dom: field.value === "Blue comet", model: model === "Blue comet"})});
  field.addEventListener("input", () => {
    model = field.value;
    record("reservation-input");
  });
  form.addEventListener("submit", event => {
    event.preventDefault();
    const button = document.createElement("button");
    button.textContent = "Confirm reservation " + code;
    button.addEventListener("click", () => {
      preview.textContent = "Confirmed";
      record("reservation-confirmed");
    });
    preview.replaceChildren(button);
    record("reservation-preview");
  });
  record("reservation-ready");
}
