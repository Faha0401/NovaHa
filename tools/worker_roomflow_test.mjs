// Zero-dependency Node test for the Cloudflare worker room flow
// (server/worker/src/index.js): host/joiner names in the roster, `ended`
// reopening the room after a match, non-host leave keeping the room,
// host leave sending `room_closed` to the remaining players.
//
// The worker imports `DurableObject` from "cloudflare:workers", which Node
// cannot resolve, so the import line is replaced by a minimal stub in a temp
// copy (the rest of the file is tested verbatim). Sockets are fake objects
// implementing serializeAttachment / deserializeAttachment / send; the hub is
// rebuilt from those attachments like after a hibernation wake-up.
//
// Run: node tools/worker_roomflow_test.mjs
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath, pathToFileURL } from "node:url";

const here = path.dirname(fileURLToPath(import.meta.url));
const srcPath = path.join(here, "..", "server", "worker", "src", "index.js");
let src = fs.readFileSync(srcPath, "utf8");
const importRe = /^import\s*\{\s*DurableObject\s*\}\s*from\s*["']cloudflare:workers["'];?\s*$/m;
if (!importRe.test(src)) {
  console.error("[worker] FAIL could not find the DurableObject import in index.js");
  process.exit(1);
}
src = src.replace(
  importRe,
  "class DurableObject { constructor(ctx, env) { this.ctx = ctx; this.env = env; } }",
);
const tmpPath = path.join(os.tmpdir(), `novaha-worker-roomflow-${process.pid}.mjs`);
fs.writeFileSync(tmpPath, src);
const mod = await import(pathToFileURL(tmpPath).href);
const { RoomHub } = mod;
fs.rmSync(tmpPath, { force: true });

let fails = [];
function check(cond, label, detail) {
  if (cond) console.log(`[worker] ok   ${label}${detail !== undefined ? ` (${detail})` : ""}`);
  else {
    fails.push(label);
    console.log(`[worker] FAIL ${label}${detail !== undefined ? ` (${detail})` : ""}`);
  }
}
function eq(a, b) {
  return JSON.stringify(a) === JSON.stringify(b);
}

class FakeSocket {
  constructor() {
    this.att = null;
    this.sent = [];
  }
  serializeAttachment(a) {
    this.att = JSON.parse(JSON.stringify(a));
  }
  deserializeAttachment() {
    return this.att ? { ...this.att } : null;
  }
  send(s) {
    this.sent.push(JSON.parse(s));
  }
}
class FakeCtx {
  constructor() {
    this.sockets = [];
  }
  getWebSockets() {
    return this.sockets.slice();
  }
  acceptWebSocket(ws) {
    this.sockets.push(ws);
  }
}

let nextWsId = 1;
function connect(hub, ctx) {
  // Mirrors fetch()'s websocket upgrade path (minus Cloudflare's WebSocketPair).
  hub._sync();
  const ws = new FakeSocket();
  const id = nextWsId++;
  ws.serializeAttachment({
    id,
    name: "Player",
    char: "cyt",
    ready: false,
    room: "",
    host: 0,
    started: false,
  });
  ctx.acceptWebSocket(ws);
  hub._sync();
  hub._send(id, { t: "welcome", id, ver: 1 });
  hub._send(id, { t: "rooms", rooms: hub._roomsWire() });
  return { id, ws };
}
async function send(hub, peer, msg) {
  await hub.webSocketMessage(peer.ws, JSON.stringify(msg));
}
function ofType(peer, t) {
  return peer.ws.sent.filter((m) => m.t === t);
}
function last(peer, t) {
  const all = ofType(peer, t);
  return all.length ? all[all.length - 1] : undefined;
}
function names(room) {
  return (room?.players ?? []).map((p) => p.name);
}
function readyNames(room) {
  return (room?.players ?? [])
    .filter((p) => p.ready)
    .map((p) => p.name)
    .sort();
}

// ---------------------------------------------------------------- scenario
const ctx = new FakeCtx();
const hub = new RoomHub(ctx, {});
const A = connect(hub, ctx);
const B = connect(hub, ctx);
const C = connect(hub, ctx);

// Names in the create/join payloads reach the roster for every peer.
await send(hub, A, { t: "create", name: "MasterFish", char: "john", mode: "br" });
const code = last(A, "room")?.room?.code;
check(typeof code === "string" && code.length === 6, "room created", code);
check(eq(names(last(A, "room").room), ["MasterFish"]), "host name in create payload -> roster", names(last(A, "room").room));
await send(hub, B, { t: "join", code, name: "  Sidekick  ", char: "cyt" });
check(eq(names(last(A, "room").room), ["MasterFish", "Sidekick"]), "joiner name in join payload -> host roster", names(last(A, "room").room));
check(eq(names(last(B, "room").room), ["MasterFish", "Sidekick"]), "joiner sees host + own name", names(last(B, "room").room));
const listed = last(C, "rooms");
// C connected before create -> _broadcastRooms on create; refresh explicitly.
await send(hub, C, { t: "list" });
const listedRoom = last(C, "rooms").rooms.find((r) => r.code === code);
check(listedRoom && listedRoom.host === "MasterFish", "room list host name = MasterFish", JSON.stringify(listedRoom));

await send(hub, B, { t: "ready", ready: true });
check(eq(readyNames(last(A, "room").room), ["MasterFish", "Sidekick"]), "both ready");
await send(hub, A, { t: "start" });
check(!!last(A, "started") && !!last(B, "started"), "match started for both");
check(last(A, "started").room.started === true, "started -> room.started true");

// Non-host `ended` is ignored; host `ended` reopens the room.
const roomMsgsBefore = ofType(A, "room").length;
const startedMsgsBefore = ofType(A, "started").length;
await send(hub, B, { t: "ended" });
check(
  ofType(A, "room").length === roomMsgsBefore &&
    ofType(A, "started").length === startedMsgsBefore &&
    hub.rooms.get(code).started === true,
  "non-host ended ignored",
);
check(last(A, "started").room.started === true, "started event carries started=true");
await send(hub, A, { t: "ended" });
await send(hub, A, { t: "ended" });
const afterEnded = last(A, "room").room;
check(afterEnded.started === true, "host ended keeps started=true");
check(afterEnded.ended === true, "host ended marks ended=true");
check(eq(readyNames(afterEnded), ["MasterFish", "Sidekick"]), "ended leaves ready flags untouched", JSON.stringify(readyNames(afterEnded)));
check(eq((last(B, "room").room || {}).started, true) && last(B, "room").room.ended === true, "guest sees room ended (started=true, ended=true)");
check(!hub._roomsWire().some((r) => r.code === code), "ended room is not listed as open");

// Hibernation wake-up: rebuild the hub from the socket attachments only.
const hub2 = new RoomHub(ctx, {});
hub2._sync();
const rebuilt = hub2._roomWire(code);
check(
  !!rebuilt && rebuilt.started === true && rebuilt.ended === true && eq(names(rebuilt), ["MasterFish", "Sidekick"]),
  "attachments survive wake-up with ended state",
  JSON.stringify(rebuilt),
);

// Ended room is closed to joins.
await send(hub2, C, { t: "join", code, name: "Third", char: "kaho" });
check(
  !C.ws.deserializeAttachment().room && last(C, "error")?.message === "Room " + code + " has ended",
  "join rejected on ended room (has ended)",
  JSON.stringify(last(C, "error")),
);
check(eq(names(last(A, "room").room), ["MasterFish", "Sidekick"]), "ended room roster unchanged after rejected join");

// Non-host leaves after the match ended: room stays, host roster shrinks.
await send(hub2, B, { t: "leave" });
check(!!last(B, "left") && last(B, "left").reason === "You left the room", "guest got self left reason");
const hostRoomAfterGuestLeave = last(A, "room").room;
check(eq(names(hostRoomAfterGuestLeave), ["MasterFish"]) && hostRoomAfterGuestLeave.started === true, "room stays for host after guest leave", JSON.stringify(names(hostRoomAfterGuestLeave)));
check(ofType(A, "room_closed").length === 0, "host not told room closed by guest leave");
check(hub2.rooms.has(code) && !hub2._roomsWire().some((r) => r.code === code), "ended room still alive but not listed after guest leave");
await send(hub2, A, { t: "leave" });
check(!!last(A, "left") && last(A, "left").reason === "You left the room", "host got self left reason");
check(!hub2.rooms.has(code) && hub2._roomsWire().length === 0, "ended room deleted after its last player left");

// Room master leaves a live lobby room: remaining client gets room_closed.
const H = connect(hub2, ctx);
await send(hub2, H, { t: "create", name: "Boss", char: "cyt" });
const lobbyCode = last(H, "room").room.code;
await send(hub2, C, { t: "join", code: lobbyCode, name: "Third", char: "kaho" });
check(eq(names(last(H, "room").room), ["Boss", "Third"]), "third joined the new lobby room", JSON.stringify(names(last(H, "room").room)));
await send(hub2, H, { t: "leave" });
check(!!last(H, "left") && last(H, "left").reason === "You left the room", "host got self left reason");
const closed = last(C, "room_closed");
check(!!closed && closed.reason === "Room master left" && closed.name === "Boss", "remaining client got room_closed(reason=Room master left, name=Boss)", JSON.stringify(closed));
check(ofType(C, "left").length === 0, "remaining client got no plain left event");
check(C.ws.deserializeAttachment().room === "", "remaining client attachment room cleared");
check(!hub2.rooms.has(lobbyCode) && hub2._roomsWire().length === 0, "room deleted after host leave");

// Disconnect semantics: non-host close keeps the room; host close sends room_closed.
const D = connect(hub2, ctx);
const E = connect(hub2, ctx);
const F = connect(hub2, ctx);
await send(hub2, D, { t: "create", name: "Dana", char: "cyt", mode: "brawl" });
const code2 = last(D, "room").room.code;
await send(hub2, E, { t: "join", code: code2, name: "Eve", char: "cyt" });
await send(hub2, F, { t: "join", code: code2, name: "Finn", char: "cyt" });
await hub2.webSocketClose(E.ws, 1000, "", true);
check(hub2.rooms.has(code2) && eq(names(last(D, "room").room), ["Dana", "Finn"]), "non-host socket close keeps the room", JSON.stringify(names(last(D, "room").room)));
await hub2.webSocketClose(D.ws, 1000, "", true);
const closedF = last(F, "room_closed");
check(!!closedF && closedF.reason === "Room master left" && closedF.name === "Dana", "host socket close -> room_closed to remaining", JSON.stringify(closedF));
check(hub2.rooms.size === 0, "room deleted after host disconnect");

// Health endpoint (no websocket needed).
const health = await mod.default.fetch(new Request("https://example.test/health"), {});
const healthJson = await health.json();
check(healthJson.ok === true && healthJson.ver === 1, "fetch /health ok");

console.log(`[worker] ${fails.length === 0 ? "ALL PASS" : "FAILED: " + JSON.stringify(fails)}`);
process.exit(fails.length === 0 ? 0 : 1);
