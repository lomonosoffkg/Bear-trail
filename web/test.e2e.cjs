const assert = require("node:assert/strict");
const { spawn } = require("node:child_process");
const { createServer } = require("node:net");
const { mkdtemp, rm } = require("node:fs/promises");
const { tmpdir } = require("node:os");
const { resolve } = require("node:path");
const { randomBytes } = require("node:crypto");
const { test } = require("node:test");
const { setTimeout: delay } = require("node:timers/promises");
const { chromium } = require("playwright");

const repo = resolve(__dirname, "..");
const credentials = (email) => ({
  email,
  password: randomBytes(24).toString("hex"),
});

async function freePort() {
  const server = createServer();
  await new Promise((ready) => server.listen(0, "127.0.0.1", ready));
  const { port } = server.address();
  await new Promise((ready) => server.close(ready));
  return port;
}

async function ready(url, isRpc = false) {
  for (let i = 0; i < 140; i++) {
    try {
      const response = await fetch(
        url,
        isRpc
          ? {
              method: "POST",
              headers: { "Content-Type": "application/json" },
              body: '{"action":"snapshot","input":{}}',
            }
          : {},
      );
      if (response.ok) {
        await response.arrayBuffer();
        return;
      }
    } catch {
      // The child process may still be compiling or binding its port.
    }
    await delay(250);
  }
  throw Error(`Server never responded at ${url}`);
}

test(
  "Responsive web booking, administration and partner commission use the Android RPC",
  { timeout: 120000 },
  async (context) => {
    const directory = await mkdtemp(resolve(tmpdir(), "bear-web-"));
    const admin = credentials("admin@beartrail.test");
    const owner = credentials("owner@beartrail.test");
    const client = credentials("client@beartrail.test");
    const apiPort = await freePort();
    const webPort = await freePort();
    const api = `http://127.0.0.1:${apiPort}/rpc`;
    const url = `http://127.0.0.1:${webPort}`;
    const processes = [];
    let log = "";
    function start(command, args, env) {
      const child = spawn(command, args, {
        cwd: repo,
        env: { ...process.env, ...env },
        stdio: ["ignore", "pipe", "pipe"],
      });
      child.on("error", (error) => {
        log += error.message;
      });
      for (const stream of [child.stdout, child.stderr])
        stream.on("data", (data) => {
          log += data;
        });
      processes.push(child);
    }
    context.after(async () => {
      for (const child of processes) child.kill();
      await Promise.all(
        processes.map((child) =>
          child.exitCode !== null || child.signalCode !== null || !child.pid
            ? undefined
            : new Promise((done) => child.once("exit", done)),
        ),
      );
      await rm(directory, { recursive: true, force: true });
    });
    start(process.env.DART_BIN || "dart", ["run", "bin/server.dart"], {
      PORT: apiPort,
      BEAR_DATA_DIR: directory,
      BEAR_ADMIN_EMAIL: admin.email,
      BEAR_ADMIN_PASSWORD: admin.password,
    });
    start(process.execPath, ["web/server.mjs"], {
      WEB_PORT: webPort,
      BEAR_RPC_URL: api,
    });
    try {
      await Promise.all([ready(url), ready(api, true)]);
    } catch (error) {
      throw Error(`${error.message}\n${log}`);
    }
    const browser = await chromium.launch({
      executablePath: process.env.CHROMIUM_BIN || undefined,
      args: ["--no-sandbox"],
    });
    context.after(() => browser.close());
    const page = await browser.newPage({
      viewport: { width: 1440, height: 950 },
    });
    const errors = [];
    page.on("pageerror", (error) => errors.push(error.message));
    page.setDefaultTimeout(10000);
    await page.goto(url);
    await page.locator(".card").nth(3).waitFor();
    assert.equal(await page.locator(".card").count(), 4);
    assert.ok((await page.request.get(url + "/media/expedition.webp")).ok());
    await page.getByRole("button", { name: "Jeep", exact: true }).click();
    assert.equal(await page.locator(".card").count(), 1);
    assert.match(await page.locator(".card h3").textContent(), /Rubicon/);
    await page.getByRole("button", { name: "Все", exact: true }).click();
    await page.locator("#language").selectOption("en");
    await page.getByRole("heading", { name: "Our fleet" }).waitFor();
    await page.locator("#language").selectOption("ky");
    await page.getByRole("heading", { name: "Биздин автопарк" }).waitFor();
    await page.locator("#language").selectOption("ru");
    await page.getByRole("button", { name: "Открыть маршрут" }).first().click();
    await page.getByRole("heading", { name: "Программа по дням" }).waitFor();
    await page.getByRole("button", { name: "Закрыть", exact: true }).click();
    if (process.env.BEAR_TEST_SCREENSHOT) {
      await page.evaluate(() =>
        window.scrollTo({ top: 0, behavior: "instant" }),
      );
      await page.screenshot({ path: process.env.BEAR_TEST_SCREENSHOT });
    }
    for (const language of ["en", "ky", "ru"]) {
      await page.locator("#language").selectOption(language);
      for (const width of [320, 390, 768, 1440]) {
        await page.setViewportSize({ width, height: 900 });
        const [documentWidth, viewportWidth] = await page.evaluate(() => [
          document.documentElement.scrollWidth,
          innerWidth,
        ]);
        assert.ok(
          documentWidth <= viewportWidth,
          `Horizontal overflow at ${width}px (${language})`,
        );
      }
    }

    const modal = page.locator("dialog");
    const openAccount = () => page.locator("header .account").click();
    const logout = () =>
      modal.getByRole("button", { name: "Выйти", exact: true }).click();
    const close = () =>
      modal.getByRole("button", { name: "Закрыть", exact: true }).click();
    const fillAuth = async (data) => {
      await modal.locator("[name=email]").fill(data.email);
      await modal.locator("[name=password]").fill(data.password);
    };
    const login = async (data) => {
      await fillAuth(data);
      await modal.getByRole("button", { name: "Войти", exact: true }).click();
    };
    const register = async (data) => {
      await modal
        .getByRole("button", { name: "Регистрация", exact: true })
        .click();
      await fillAuth(data);
      await modal
        .getByRole("button", { name: "Регистрация", exact: true })
        .click();
      await modal.getByText("Аккаунт создан.", { exact: false }).waitFor();
      await login(data);
    };
    const day = (offset) =>
      new Date(Date.now() + offset * 86400000).toISOString().slice(0, 10);
    const fillDates = async (scope) => {
      await scope.locator("[name=start]").fill(day(5));
      await scope.locator("[name=end]").fill(day(7));
    };

    await fillDates(page.locator("#search"));
    await page.getByRole("button", { name: "Найти автомобиль" }).click();
    await page.getByText("Доступные автомобили на выбранные даты").waitFor();
    await page
      .locator(".card")
      .first()
      .getByRole("button", { name: "Забронировать" })
      .click();
    await modal.getByLabel("Палатка на крыше", { exact: false }).check();
    await modal.getByLabel("Доставка в аэропорт", { exact: false }).check();
    assert.match(
      await modal.locator("#book-total").textContent(),
      /25\s?500 KGS/,
    );
    await modal.getByRole("button", { name: "Забронировать" }).click();
    await register(client);
    await modal.locator("#book-total").waitFor();
    assert.ok(
      await modal.getByLabel("Палатка на крыше", { exact: false }).isChecked(),
    );
    await modal.getByRole("button", { name: "Забронировать" }).click();
    await modal.getByText("Заявка отправлена", { exact: true }).waitFor();
    assert.equal(await page.locator(".card").count(), 3);
    await close();
    await page.getByRole("button", { name: "Сбросить даты" }).click();
    await page
      .locator(".card")
      .first()
      .getByRole("button", { name: "Забронировать" })
      .click();
    await fillDates(modal);
    await modal.getByRole("button", { name: "Забронировать" }).click();
    await modal.getByText("Эти даты уже заняты").waitFor();
    await close();
    await openAccount();
    await logout();

    await openAccount();
    await login(admin);
    await modal
      .getByRole("heading", { name: "Панель администратора" })
      .waitFor();
    await modal
      .getByRole("button", { name: "Подтвердить", exact: true })
      .click();
    await modal.getByText(/Подтверждено/).waitFor();
    await modal.getByText("Настройки аренды", { exact: true }).click();
    await modal.getByLabel("Маркетплейс", { exact: true }).check();
    await modal.getByRole("button", { name: "Сохранить", exact: true }).click();
    await modal.getByText("Сохранено", { exact: true }).waitFor();
    await logout();

    await page.getByRole("button", { name: "Подать заявку" }).click();
    await register(owner);
    await modal
      .getByRole("heading", { name: "Предложить свой автомобиль" })
      .waitFor();
    await modal.locator("[name=model]").fill("Toyota 4Runner Partner");
    await modal.locator("[name=edition]").fill("Trail");
    await modal.locator("[name=engine]").fill("4.0 L V6");
    await modal.locator("[name=rate]").fill("10000");
    await modal.locator("[name=seats]").fill("5");
    await modal.getByRole("button", { name: "Сохранить", exact: true }).click();
    await modal.getByText(/Скрыт \/ на модерации/).waitFor();
    assert.equal(await page.locator(".card").count(), 4);
    await logout();

    await openAccount();
    await login(admin);
    await modal.locator("summary").filter({ hasText: "Автопарк" }).click();
    const listing = modal
      .locator(".row")
      .filter({ hasText: "Toyota 4Runner Partner" });
    await listing.getByRole("button", { name: "Изменить автомобиль" }).click();
    await modal.getByLabel("В каталоге", { exact: true }).check();
    await modal.getByRole("button", { name: "Сохранить", exact: true }).click();
    await modal.getByText("Сохранено", { exact: true }).waitFor();
    assert.equal(await page.locator(".card").count(), 5);
    await logout();

    await openAccount();
    await login(client);
    await modal.getByRole("heading", { name: "Личный кабинет" }).waitFor();
    await close();
    await page
      .locator(".card")
      .filter({ hasText: "Toyota 4Runner Partner" })
      .getByRole("button", { name: "Забронировать" })
      .click();
    await fillDates(modal);
    await modal.getByRole("button", { name: "Забронировать" }).click();
    await modal.getByText("Заявка отправлена", { exact: true }).waitFor();
    await logout();
    await openAccount();
    await login(owner);
    await modal
      .getByRole("heading", { name: "Бронирования ваших автомобилей" })
      .waitFor();
    assert.match(
      await modal.locator(".order").textContent(),
      /Комиссия\s+3\s?000 KGS/,
    );
    await logout();
    await openAccount();
    await login(client);
    const partnerOrder = modal
      .locator(".order")
      .filter({ hasText: "Toyota 4Runner Partner" });
    page.once("dialog", (confirmation) => confirmation.accept());
    await partnerOrder
      .getByRole("button", { name: "Отменить", exact: true })
      .click();
    await partnerOrder.getByText(/Отменено/).waitFor();
    await close();
    await fillDates(page.locator("#search"));
    await page.getByRole("button", { name: "Найти автомобиль" }).click();
    await page.getByText("Доступные автомобили на выбранные даты").waitFor();
    assert.equal(await page.locator(".card").count(), 4);
    assert.deepEqual(errors, []);
  },
);
