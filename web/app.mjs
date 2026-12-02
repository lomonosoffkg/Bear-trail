import { translate } from "./i18n.mjs";

const $ = (selector) => document.querySelector(selector);
const dialog = $("#dialog");
const body = $("#dialog-body");
const search = $("#search");
const languages = ["ru", "en", "ky"];
const photos = ["trail", "limited", "trd", "rubicon"];
const routeFields = [
  "name",
  "duration",
  "path",
  "season",
  "gear",
  "plan",
  "stops",
];
const routeLinks = ["photo", "video", "gpx", "map"];
let lang = localStorage.getItem("bear-trail-language");
if (!languages.includes(lang)) lang = "ru";
let token = sessionStorage.getItem("bear-trail-session");
let state;
let section = "all";
let dates;
let availableIds;
let currentView;
let pendingBooking;
const t = (key) => translate(lang, key);
const local = (values) => values?.[lang] ?? values?.ru ?? "";
const esc = (value) =>
  String(value ?? "").replace(
    /[&<>"']/g,
    (char) =>
      ({ "&": "&amp;", "<": "&lt;", ">": "&gt;", '"': "&quot;", "'": "&#39;" })[
        char
      ],
  );
const button = (title, action, id = "", style = "secondary") =>
  `<button type="button" class="${style}" data-action="${action}" data-id="${esc(id)}">${esc(title)}</button>`;
const money = (value) =>
  `${new Intl.NumberFormat(lang === "ky" ? "ky-KG" : lang).format(value)} KGS`;
const today = () =>
  new Intl.DateTimeFormat("en-CA", {
    timeZone: "Asia/Bishkek",
    day: "2-digit",
    month: "2-digit",
    year: "numeric",
  }).format(new Date());
const addDays = (date, days) =>
  new Date(Date.parse(date) + days * 86400000).toISOString().slice(0, 10);
const span = (start, end) => (Date.parse(end) - Date.parse(start)) / 86400000;
const checked = (value) => (value ? "checked" : "");
const options = (values, value) =>
  values
    .map(
      ([key, label]) =>
        `<option value="${esc(key)}" ${key === value ? "selected" : ""}>${esc(label)}</option>`,
    )
    .join("");
const input = (label, name, value = "", type = "text", attrs = "required") =>
  `<label>${esc(label)}<input type="${type}" name="${name}" value="${esc(value)}" ${attrs}></label>`;
const checkbox = (label, name, value = false, id = "on") =>
  `<label class="check"><input type="checkbox" name="${name}" value="${esc(id)}" ${checked(value)}>${esc(label)}</label>`;
const form = (action, content, label, id = "") =>
  `<form class="stack" data-form="${action}" data-id="${esc(id)}">${content}<button class="primary">${esc(label)}</button></form>`;
const info = (text) => `<p class="muted">${esc(text)}</p>`;
const extraName = (id, extra) => local(extra?.names) || t(id);
const once = (id, extra) => extra.once ?? id === "airport";
const publicCars = () =>
  (state?.cars ?? []).filter(
    (car) => car.active && (!car.owner || state.settings.market),
  );
const isAdmin = () => state?.user?.role === "admin";
const modes = () =>
  ["self", "driver"].filter((mode) => !state || state.settings[mode]);

async function rpc(action, input = {}) {
  let response;
  try {
    response = await fetch("/rpc", {
      method: "POST",
      headers: {
        "Content-Type": "application/json",
        ...(token ? { Authorization: `Bearer ${token}` } : {}),
      },
      body: JSON.stringify({ action, input }),
      signal: AbortSignal.timeout(20000),
    });
  } catch {
    throw Error("networkError");
  }
  const result = await response.json().catch(() => {
    throw Error("networkError");
  });
  if (!response.ok) throw Error(result.error || "networkError");
  return result;
}

function setToken(value) {
  token = value;
  if (value) sessionStorage.setItem("bear-trail-session", value);
  else sessionStorage.removeItem("bear-trail-session");
}

function notice(element, message = "", error = false) {
  element.textContent = message;
  element.hidden = !message;
  element.classList.toggle("error", error);
}

function translatePage() {
  document.documentElement.lang = lang;
  document.title = `Bear Trail — 4×4 ${t("kyrgyzstan").split(" · ")[1]}`;
  $("#language").setAttribute("aria-label", t("language"));
  $(".close").setAttribute("aria-label", t("close"));
  document.querySelectorAll("[data-t]").forEach((el) => {
    el.textContent = t(el.dataset.t);
  });
  $(".account [data-t]").textContent = t(state?.user ? "cabinet" : "account");
}

function render() {
  translatePage();
  const mode = search.elements.mode.value;
  search.elements.mode.innerHTML = options(
    modes().map((id) => [id, t(id)]),
    mode,
  );
  search.querySelector("button").disabled = !modes().length;
  $("#filters").innerHTML =
    [
      ["all", t("all")],
      ["toyota", "Toyota"],
      ["jeep", "Jeep"],
    ]
      .map(
        ([id, title]) =>
          `<button type="button" data-action="filter" data-id="${id}" aria-pressed="${id === section}">${esc(title)}</button>`,
      )
      .join("") + (dates ? button(t("reset"), "reset") : "");
  const cars = publicCars().filter(
    (car) =>
      (!availableIds || availableIds.has(car.id)) &&
      (section === "all" || car.model.toLowerCase().includes(section)),
  );
  $("#cars").innerHTML = !state
    ? info(t("loading"))
    : cars
        .map(
          (car) => `
    <article class="card">
      <div class="car-media">${photos.includes(car.image) ? `<img loading="lazy" src="/assets/fleet/${car.image}.jpg" alt="${esc(car.model)}">` : ""}<span>${car.owner ? esc(t("listedPartner")) : "4×4"}</span></div>
      <div class="card-body"><p class="trim">${esc(car.edition)}</p><h3>${esc(car.model)}</h3>
      <p class="spec">${esc(car.engine)} · ${car.seats} ${esc(t("seats"))}</p>
      <p class="card-price"><strong>${money(car.rate)}</strong> <small>/ ${esc(t("day"))}</small></p>
      ${button(t("book"), "book", car.id, "primary")}</div>
    </article>`,
        )
        .join("") || info(t("noCars"));
  $("#route-grid").innerHTML = !state
    ? info(t("loading"))
    : state.routes
        .filter((route) => route.active)
        .map(
          (route) => `
    <article class="route-card"><p class="trim">${esc(local(route.fields.duration))}</p><h3>${esc(local(route.fields.name))}</h3><p>${esc(local(route.fields.path))}</p>
    ${button(t("routeDetails"), "route", route.id, "light")}</article>`,
        )
        .join("") || info(t("noRoutes"));
  const toyota = publicCars().filter(
    (car) => !car.owner && car.model.toLowerCase().includes("toyota 4runner"),
  );
  const ownRate = toyota.length
    ? `${t("from")} ${money(Math.min(...toyota.map((car) => car.rate)))}`
    : "—";
  $("#comparison").innerHTML =
    `<thead><tr>${["provider", "tariff", "source"].map((key) => `<th scope="col">${t(key)}</th>`).join("")}</tr></thead><tbody>
    <tr><td>Bear Trail</td><td>${ownRate}</td><td><a href="#fleet">${t("fleet")}</a></td></tr>
    <tr><td>AutoPark</td><td>$100–150</td><td><a href="https://autopark.kg/wp-content/uploads/2026/01/price-autopark-270126.pdf#page=1">AutoPark PDF</a></td></tr>
    <tr><td>Nomadica</td><td>€80–105</td><td><a href="https://nomadicatrip.com/rental/">Nomadica</a></td></tr>
    </tbody>`;
  $('#partners [data-t="partnerInfo"]').textContent = t(
    state && !state.settings.market ? "marketClosed" : "partnerInfo",
  );
}

async function refresh() {
  state = await rpc("snapshot");
  if (token && !state.user) setToken(null);
  render();
}

function show(title, html, view) {
  currentView = view;
  $("#dialog-title").textContent = title;
  body.innerHTML = html;
  notice($("#dialog-feedback"));
  if (!dialog.open) dialog.showModal();
}

function showAuth(register = false, next = "account") {
  const fields =
    input(
      t("email"),
      "email",
      "",
      "email",
      'required maxlength="254" autocomplete="email"',
    ) +
    input(
      t("password"),
      "password",
      "",
      "password",
      `required maxlength="128" ${register ? 'minlength="10" autocomplete="new-password"' : 'autocomplete="current-password"'}`,
    );
  show(
    t(register ? "register" : "login"),
    info(t(next === "book" ? "signThenBook" : "profileHint")) +
      form(
        register ? "register" : "login",
        fields,
        t(register ? "register" : "login"),
        next,
      ) +
      `<p class="row">${button(t(register ? "login" : "register"), register ? "login" : "register", next)}</p>`,
  );
}

function openBooking(carId, remembered = {}) {
  const car = publicCars().find((item) => item.id === carId);
  if (!car) throw Error("notFound");
  const route =
    remembered.route &&
    state.routes.find((r) => r.id === remembered.route && r.active);
  const extras = Object.entries(state.extras).filter(
    ([, extra]) =>
      extra.active && (!extra.cars?.length || extra.cars.includes(carId)),
  );
  const todayKey = today();
  const start = remembered.start ?? dates?.start ?? "";
  const end = remembered.end ?? dates?.end ?? "";
  const mode = remembered.mode ?? dates?.mode ?? modes()[0];
  const services = extras
    .map(([id, extra]) =>
      checkbox(
        `${extraName(id, extra)} · ${money(extra.rate)} / ${t(once(id, extra) ? "once" : "day")}`,
        "extras",
        remembered.extras?.includes(id),
        id,
      ),
    )
    .join("");
  show(
    car.model,
    `<p class="trim">${esc(car.edition)} · ${money(car.rate)} / ${t("day")}</p>` +
      (route ? info(local(route.fields.name)) : "") +
      form(
        "book",
        `<div class="row">
      ${input(t("start"), "start", start, "date", `required min="${todayKey}" max="${addDays(todayKey, 365)}"`)}
      ${input(t("end"), "end", end, "date", `required min="${addDays(todayKey, 1)}"`)}
    </div>${info(t("datesHint"))}
    <label>${t("mode")}<select name="mode" required>${options(
      modes().map((id) => [id, t(id)]),
      mode,
    )}</select></label>
    ${services ? `<h3>${t("extras")}</h3>${services}` : ""}
    <p aria-live="polite" id="book-total"></p>`,
        t("book"),
        car.id,
      ),
    { name: "book", id: carId },
  );
  const booking = body.querySelector("form");
  const update = () => {
    const data = new FormData(booking);
    const days = span(data.get("start"), data.get("end"));
    const base =
      car.rate +
      (data.get("mode") === "driver" ? state.settings.driverRate : 0);
    const extrasTotal = data
      .getAll("extras")
      .reduce(
        (total, id) =>
          total +
          state.extras[id].rate * (once(id, state.extras[id]) ? 1 : days),
        0,
      );
    $("#book-total").textContent =
      days >= 1 && days <= 30
        ? `${t("total")} · ${money(base * days + extrasTotal)}`
        : "";
    booking.querySelector("button").disabled = !modes().length;
  };
  booking.addEventListener("input", update);
  update();
}

function showRoute(id) {
  const route = state?.routes.find((item) => item.id === id && item.active);
  if (!route) throw Error("notFound");
  const fields = route.fields;
  const links = routeLinks.filter((key) => {
    try {
      return new URL(route[key]).protocol === "https:";
    } catch {
      return false;
    }
  });
  show(
    local(fields.name),
    `<div class="stack">
    ${info(local(fields.duration))}<p>${esc(local(fields.path))}</p>
    <p><strong>${t("routeSeason")}</strong> · ${esc(local(fields.season))}</p>
    <p><strong>${t("routeGear")}</strong> · ${esc(local(fields.gear))}</p>
    <h3>${t("routePlan")}</h3><p class="plan">${esc(local(fields.plan))}</p>
    ${local(fields.stops) ? `<p class="plan">${esc(local(fields.stops))}</p>` : ""}
    ${links.length ? `<div class="row">${links.map((key) => `<a href="${esc(route[key])}">${t("routeLink" + key)}</a>`).join("")}</div>` : ""}
    ${info(t("routeWarning"))}<a class="button primary" href="#fleet" data-action="route-fleet">${t("routeCars")}</a>
    </div>`,
    { name: "route", id },
  );
}

function orderList(orders, admin = false, ownership = false) {
  return orders.length
    ? orders
        .map((order) => {
          const allowed = ownership
            ? []
            : ({
                pending: admin
                  ? [
                      ["confirm", "confirmed"],
                      ["cancel", "cancelled"],
                    ]
                  : [["cancel", "cancelled"]],
                confirmed: admin
                  ? [
                      ["complete", "completed"],
                      ["cancel", "cancelled"],
                    ]
                  : [],
              }[order.status] ?? []);
          return `<article class="order stack">
      <strong>${esc(order.model)} · ${esc(order.edition)}</strong>
      <p>${esc(order.start)} — ${esc(order.end)} · ${esc(t(order.mode))}</p>
      <p>${esc(t(order.status))} · ${money(order.total)}${order.owner && (ownership || admin) ? ` · ${t("commission")} ${money(order.commission)}` : ""}</p>
      ${order.extras?.length ? info(order.extras.map((extra) => extraName(extra.id, extra)).join(", ")) : ""}
      ${admin && order.email ? info(order.email) : ""}
      ${allowed.length ? `<div class="row">${allowed.map(([label, status]) => button(t(label), `status-${status}`, order.id)).join("")}</div>` : ""}
    </article>`;
        })
        .join("")
    : info(t("empty"));
}

function showAccount() {
  if (!state?.user) return showAuth();
  if (isAdmin()) return showAdmin();
  const owned = state.owned ?? [];
  const userOrders = state.orders.filter(
    (order) => order.user === state.user.id || order.email === state.user.email,
  );
  const ownerOrders = state.orders.filter(
    (order) => order.owner === state.user.id && order.user !== state.user.id,
  );
  show(
    t("cabinet"),
    `<div class="stack">
    <div class="row">${info(state.user.email)}${button(t("logout"), "logout")}</div>
    <h3>${t("orders")}</h3>${orderList(userOrders)}
    ${owned.length || state.settings.market ? `<h3>${t("owned")}</h3>${owned.map((car) => `<div class="row">${esc(car.model)} · ${t(car.active ? "active" : "pendingReview")}${state.settings.market ? button(t("editCar"), "edit-car", car.id) : ""}</div>`).join("") || info(t("noOwned"))}` : ""}
    ${state.settings.market ? button(t("listCar"), "edit-car") : ""}
    ${ownerOrders.length ? `<h3>${t("ownerOrders")}</h3>${orderList(ownerOrders, false, true)}` : ""}
    </div>`,
  );
}

function showAdmin() {
  const { settings, cars, routes, extras, orders, user } = state;
  const settingsForm = form(
    "settings",
    ["self", "driver", "market"]
      .map((key) => checkbox(t(key), key, settings[key]))
      .join("") +
      input(
        t("driverRate"),
        "driverRate",
        settings.driverRate,
        "number",
        'required min="0" max="100000"',
      ) +
      input(
        t("usdRate"),
        "usdRate",
        settings.usdRate,
        "number",
        'required min="1" max="1000" step="any"',
      ) +
      input(
        t("commission") + " (%)",
        "commission",
        settings.commission,
        "number",
        'required min="0" max="100"',
      ),
    t("save"),
  );
  const details = (key, content, open = false) =>
    `<details ${open ? "open" : ""}><summary>${t(key)}</summary><div class="stack">${content}</div></details>`;
  show(
    t("adminTitle"),
    `<div class="stack">
    <div class="row">${info(user.email)}${button(t("logout"), "logout")}</div>
    ${details("orders", orderList([...orders].reverse(), true), true)}
    ${details("settings", settingsForm)}
    ${details("fleet", button(t("addCar"), "edit-car") + cars.map((car) => `<div class="row">${esc(car.model)} · ${esc(car.edition)} · ${t(car.active ? "active" : "inactive")} ${car.owner ? "· " + t("listedPartner") : ""}${button(t("editCar"), "edit-car", car.id)}</div>`).join(""))}
    ${details(
      "extras",
      button(t("addExtra"), "edit-extra") +
        Object.entries(extras)
          .filter(([, extra]) => !extra.deleted)
          .map(([id, extra]) => button(extraName(id, extra), "edit-extra", id))
          .join(""),
    )}
    ${details("routes", button(t("routeAdd"), "edit-route") + routes.map((route) => button(local(route.fields.name), "edit-route", route.id)).join(""))}
    </div>`,
  );
}

function showCar(id) {
  if (!isAdmin() && !state?.settings.market) throw Error("forbidden");
  const car =
    (isAdmin() ? state.cars : state.owned).find((item) => item.id === id) ?? {};
  const fields =
    ["model", "edition", "engine"]
      .map((key) =>
        input(t(key), key, car[key], "text", 'required maxlength="65"'),
      )
      .join("") +
    input(
      t("rate"),
      "rate",
      car.rate,
      "number",
      'required min="1" max="1000000"',
    ) +
    input(
      t("seats"),
      "seats",
      car.seats,
      "number",
      'required min="1" max="12"',
    );
  show(
    t(id ? "editCar" : isAdmin() ? "addCar" : "listCar"),
    (isAdmin()
      ? ""
      : info(
          `${t("review")} ${t("commission")} · ${state.settings.commission}%`,
        )) +
      form(
        "car",
        fields +
          (isAdmin()
            ? checkbox(t("active"), "active", car.active ?? true) +
              `<label>${t("photo")}<select name="image">${options([["", t("noPhoto")], ...photos.map((key) => [key, key])], car.image ?? "")}</select></label>`
            : ""),
        t("save"),
        id,
      ),
  );
}

function showExtra(id) {
  const extra = state.extras[id] ?? {};
  const fields =
    languages
      .map(
        (key) => `<div class="row">
    ${input(t("extraName") + " · " + key.toUpperCase(), "name-" + key, extra.names?.[key] || (id && !extra.names ? translate(key, id) : ""), "text", 'required maxlength="100"')}
    ${input(t("extraDescription") + " · " + key.toUpperCase(), "desc-" + key, extra.descriptions?.[key], "text", 'maxlength="500"')}
    </div>`,
      )
      .join("") +
    input(
      t("rate"),
      "rate",
      extra.rate,
      "number",
      'required min="0" max="100000"',
    ) +
    input(
      t("extraStock"),
      "stock",
      extra.stock ?? "",
      "number",
      'min="0" max="10000"',
    ) +
    checkbox(t("once"), "once", once(id, extra)) +
    checkbox(t("active"), "active", extra.active ?? true) +
    info(t("extraCars")) +
    state.cars
      .map((car) =>
        checkbox(
          `${car.model} · ${car.edition}`,
          "cars",
          extra.cars?.includes(car.id),
          car.id,
        ),
      )
      .join("");
  show(
    id ? extraName(id, extra) : t("addExtra"),
    form("extra", fields, t("save"), id) +
      (id ? button(t("deleteExtra"), "delete-extra", id) : ""),
  );
}

function showRouteEditor(id) {
  const route = state.routes.find((item) => item.id === id) ?? {};
  const fields = languages
    .map(
      (key) =>
        `<details ${key === lang ? "open" : ""}><summary>${key.toUpperCase()}</summary><div class="stack">${routeFields
          .map(
            (field) =>
              `<label>${t("routeField" + field)}<textarea name="${field}-${key}" maxlength="4000" ${field === "name" ? "required" : ""}>${esc(route.fields?.[field]?.[key])}</textarea></label>`,
          )
          .join("")}</div></details>`,
    )
    .join("");
  show(
    id ? local(route.fields.name) : t("routeAdd"),
    form(
      "route",
      fields +
        routeLinks
          .map((key) =>
            input(
              t("routeLink" + key),
              key,
              route[key],
              "url",
              'maxlength="2000"',
            ),
          )
          .join("") +
        checkbox(t("active"), "active", route.active ?? true),
      t("save"),
      id,
    ) + (id ? button(t("deleteRoute"), "delete-route", id) : ""),
  );
  body.querySelector("form").addEventListener(
    "invalid",
    (event) => {
      const details = event.target.closest("details");
      if (details) details.open = true;
    },
    true,
  );
}

function showPartner() {
  if (!state?.settings.market)
    return show(t("partners"), info(t("marketClosed")));
  if (!state.user) return showAuth(false, "partner");
  showCar("");
}

async function searchCars(query) {
  if (!modes().includes(query.mode)) throw Error("modeDisabled");
  const days = span(query.start, query.end);
  if (
    !(
      days >= 1 &&
      days <= 30 &&
      query.start >= today() &&
      query.start <= addDays(today(), 365)
    )
  ) {
    throw Error("invalidDates");
  }
  const results = await Promise.all(
    publicCars().map(async (car) => {
      const { ranges } = await rpc("availability", { car: car.id });
      return ranges.some(
        (range) => range.start < query.end && range.end > query.start,
      )
        ? null
        : car.id;
    }),
  );
  dates = query;
  availableIds = new Set(results.filter(Boolean));
}

function datesFrom(data) {
  return {
    start: data.get("start"),
    end: data.get("end"),
    mode: data.get("mode"),
  };
}

const idField = (id) => (id ? { id } : {});
const translatedFields = (data, prefix) =>
  Object.fromEntries(
    languages.map((key) => [key, data.get(`${prefix}-${key}`)]),
  );

async function submit(action, data, id) {
  switch (action) {
    case "register": {
      const credentials = {
        email: data.get("email"),
        password: data.get("password"),
      };
      await rpc("register", credentials);
      showAuth(false, id);
      body.querySelector("[name=email]").value = credentials.email;
      notice($("#dialog-feedback"), t("registered"));
      return;
    }
    case "login": {
      const result = await rpc("login", {
        email: data.get("email"),
        password: data.get("password"),
      });
      setToken(result.token);
      await refresh();
      if (id === "book" && pendingBooking)
        openBooking(pendingBooking.car, pendingBooking);
      else if (id === "partner") showPartner();
      else showAccount();
      return;
    }
    case "book": {
      const booking = {
        car: id,
        ...datesFrom(data),
        extras: data.getAll("extras"),
      };
      const length = span(booking.start, booking.end);
      if (!(length >= 1 && length <= 30)) throw Error("invalidDates");
      if (!state.user) {
        pendingBooking = booking;
        showAuth(false, "book");
        return;
      }
      await rpc("book", booking);
      pendingBooking = undefined;
      if (dates && booking.start < dates.end && booking.end > dates.start)
        availableIds?.delete(id);
      await refresh();
      showAccount();
      notice($("#dialog-feedback"), t("booked"));
      return;
    }
    case "settings":
      await rpc("settings", {
        ...Object.fromEntries(
          ["self", "driver", "market"].map((key) => [key, data.has(key)]),
        ),
        ...Object.fromEntries(
          ["driverRate", "usdRate", "commission"].map((key) => [
            key,
            Number(data.get(key)),
          ]),
        ),
      });
      break;
    case "car":
      await rpc("saveCar", {
        ...idField(id),
        model: data.get("model"),
        edition: data.get("edition"),
        engine: data.get("engine"),
        rate: Number(data.get("rate")),
        seats: Number(data.get("seats")),
        active: data.has("active"),
        image: data.get("image") ?? "",
      });
      break;
    case "extra":
      await rpc("saveExtra", {
        ...idField(id),
        rate: Number(data.get("rate")),
        stock: data.get("stock") === "" ? null : Number(data.get("stock")),
        active: data.has("active"),
        once: data.has("once"),
        cars: data.getAll("cars"),
        names: translatedFields(data, "name"),
        descriptions: translatedFields(data, "desc"),
      });
      break;
    case "route":
      await rpc("saveRoute", {
        ...idField(id),
        active: data.has("active"),
        fields: Object.fromEntries(
          routeFields.map((key) => [key, translatedFields(data, key)]),
        ),
        ...Object.fromEntries(routeLinks.map((key) => [key, data.get(key)])),
      });
      break;
  }
  await refresh();
  showAccount();
  notice($("#dialog-feedback"), t("saved"));
}

let busy = false;
async function perform(control, callback, feedback = $("#dialog-feedback")) {
  if (busy) return;
  busy = true;
  if (control instanceof HTMLButtonElement) control.disabled = true;
  notice(feedback);
  try {
    await callback();
  } catch (error) {
    if (error.message === "signInRequired") {
      setToken(null);
      await refresh().catch(() => {});
      showAuth();
    }
    const translated = t(error.message);
    notice(
      feedback,
      translated === error.message ? t("error") : translated,
      true,
    );
  } finally {
    if (control instanceof HTMLButtonElement) control.disabled = false;
    busy = false;
  }
}

let selectedRoute;
document.addEventListener("click", (event) => {
  const control = event.target.closest("[data-action]");
  if (!control) return;
  const { action, id } = control.dataset;
  if (action === "close") return dialog.close();
  if (action === "route-fleet") {
    selectedRoute = currentView?.id;
    return dialog.close();
  }
  void perform(
    control,
    async () => {
      switch (action) {
        case "filter":
          section = id;
          render();
          break;
        case "reset":
          dates = undefined;
          availableIds = undefined;
          search.elements.start.value = "";
          search.elements.end.value = "";
          notice($("#search-feedback"));
          render();
          break;
        case "account":
          if (!state) await refresh();
          showAccount();
          break;
        case "partner":
          if (!state) await refresh();
          showPartner();
          break;
        case "book":
          openBooking(id, { route: selectedRoute });
          break;
        case "route":
          showRoute(id);
          break;
        case "login":
        case "register":
          showAuth(action === "register", id);
          break;
        case "logout":
          await rpc("logout");
          setToken(null);
          pendingBooking = undefined;
          await refresh();
          dialog.close();
          break;
        case "edit-car":
          showCar(id);
          break;
        case "edit-extra":
          showExtra(id);
          break;
        case "edit-route":
          showRouteEditor(id);
          break;
        case "delete-extra":
        case "delete-route":
          if (!confirm(t("deletion"))) break;
          await rpc(action === "delete-extra" ? "deleteExtra" : "deleteRoute", {
            id,
          });
          await refresh();
          showAccount();
          break;
        case "status-confirmed":
        case "status-completed":
        case "status-cancelled":
          if (action === "status-cancelled" && !confirm(t("cancelPrompt")))
            break;
          await rpc("status", { id, status: action.slice(7) });
          if (dates)
            await searchCars(dates).catch(() => {
              availableIds = undefined;
            });
          await refresh();
          showAccount();
          break;
        case "retry":
          await load();
          break;
      }
    },
    dialog.open ? $("#dialog-feedback") : $("#search-feedback"),
  );
});

dialog.addEventListener("close", () => {
  currentView = undefined;
  pendingBooking = undefined;
});

search.addEventListener("submit", (event) => {
  event.preventDefault();
  const query = datesFrom(new FormData(search));
  void perform(
    event.submitter,
    async () => {
      if (!state) await refresh();
      await searchCars(query);
      section = "all";
      render();
      notice($("#search-feedback"), t("found"));
      location.hash = "fleet";
    },
    $("#search-feedback"),
  );
});

body.addEventListener("submit", (event) => {
  const target = event.target;
  if (!target.dataset.form) return;
  event.preventDefault();
  const data = new FormData(target);
  void perform(event.submitter, () =>
    submit(target.dataset.form, data, target.dataset.id),
  );
});

$("#language").value = lang;
$("#language").addEventListener("change", (event) => {
  lang = event.target.value;
  localStorage.setItem("bear-trail-language", lang);
  render();
  if (dates) notice($("#search-feedback"), t("found"));
});

const startField = search.elements.start;
const endField = search.elements.end;
startField.min = today();
startField.max = addDays(today(), 365);
endField.min = addDays(today(), 1);
startField.addEventListener("change", () => {
  endField.min = addDays(startField.value || today(), 1);
  if (endField.value && endField.value < endField.min) endField.value = "";
});

async function load() {
  try {
    await refresh();
  } catch {
    $("#cars").innerHTML =
      `${info(t("networkError"))}${button(t("retry"), "retry")}`;
    $("#route-grid").innerHTML = info(t("networkError"));
  }
}
render();
void load();
