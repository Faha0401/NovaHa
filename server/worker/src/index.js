// NovaHa Cloudflare Worker room server — WebSocket relay + room registry.
//
// Same JSON protocol as scripts/net/room_server.gd (godot --headless
// res://scenes/net/room_server.tscn). One Durable Object ("hub") owns all
// connections/rooms. Sockets use the WebSocket Hibernation API so the DO can
// sleep between messages; per-connection state lives in ws.serializeAttachment
// and rooms are rebuilt from those attachments whenever the DO wakes.
//
// Client -> server: create, join, leave, ready, char, mode, start, ended, list, ping, game
//   (+ "rtc": signaling relay for WebRTC — {t:"rtc", to, d} -> {t:"rtc", from, d})
//   "ended" (host only): the match finished — the room stays started and is
//   marked ended (unlisted, closed to joins) until the last player leaves, so
//   leaving the end screen behaves like a normal room leave: a guest leaving
//   keeps the room for the host + remaining players, the room master leaving
//   dissolves it (room_closed).
// Server -> client: welcome, room, rooms, started, left, room_closed, error, game, pong, rtc
//   "room_closed": the room master left and the room was dissolved — remaining
//   players get {t:"room_closed", reason, name} and return to the main menu.

import { DurableObject } from "cloudflare:workers";

const MAX_PLAYERS = 6;
const PROTOCOL_VERSION = 1;
const CHARS = ["cyt", "john", "kaho", "paksum", "fulk", "yoga", "boatship"];
const CODE_CHARS = "ABCDEFGHJKLMNPQRSTUVWXYZ23456789";
const MAX_NAME_LEN = 16;

function cleanName(raw) {
  let n = String(raw ?? "Player").trim().replace(/[\r\n]+/g, " ");
  if (n.length === 0) n = "Player";
  return n.length > MAX_NAME_LEN ? n.slice(0, MAX_NAME_LEN) : n;
}

function cleanChar(raw) {
  const c = String(raw ?? "cyt").trim().toLowerCase();
  return CHARS.includes(c) ? c : "cyt";
}

function cleanMode(raw) {
  return String(raw ?? "br") === "brawl" ? "brawl" : "br";
}

function newCode() {
  const buf = new Uint32Array(6);
  crypto.getRandomValues(buf);
  let code = "";
  for (let i = 0; i < 6; i++) code += CODE_CHARS[buf[i] % CODE_CHARS.length];
  return code;
}

export class RoomHub extends DurableObject {
  constructor(ctx, env) {
    super(ctx, env);
    this.clients = new Map(); // id -> { id, ws, name, char, ready, room }
    this.rooms = new Map();   // code -> { code, host, started, players: [id] }
    this.nextId = 1;
  }

  // Rebuild clients + rooms from the hibernation attachments (cheap: <= 64).
  _sync() {
    const clients = new Map();
    const rooms = new Map();
    let maxId = 0;
    for (const ws of this.ctx.getWebSockets()) {
      const a = ws.deserializeAttachment();
      if (!a || typeof a !== "object") continue;
      const id = Number(a.id) || 0;
      if (!id) continue;
      const rec = {
        id,
        ws,
        name: String(a.name || "Player"),
        char: String(a.char || "cyt"),
        ready: !!a.ready,
        room: String(a.room || ""),
      };
      clients.set(id, rec);
      if (id > maxId) maxId = id;
      if (rec.room) {
        let r = rooms.get(rec.room);
        if (!r) {
          r = {
            code: rec.room,
            host: Number(a.host) || 0,
            started: !!a.started,
            ended: !!a.ended,
            mode: cleanMode(a.mode),
            players: [],
          };
          rooms.set(rec.room, r);
        }
        r.players.push(id);
      }
    }
    this.clients = clients;
    this.rooms = rooms;
    this.nextId = maxId + 1;
  }

  _save(rec) {
    const room = rec.room ? this.rooms.get(rec.room) : null;
    rec.ws.serializeAttachment({
      id: rec.id,
      name: rec.name,
      char: rec.char,
      ready: rec.ready,
      room: rec.room,
      host: room ? Number(room.host) : 0,
      started: room ? !!room.started : false,
      ended: room ? !!room.ended : false,
      mode: room ? cleanMode(room.mode) : "br",
    });
  }

  _saveRoom(code) {
    const room = this.rooms.get(code);
    if (!room) return;
    for (const pid of room.players) {
      const c = this.clients.get(pid);
      if (c) this._save(c);
    }
  }

  _send(id, msg) {
    const c = this.clients.get(id);
    if (!c) return;
    try {
      c.ws.send(JSON.stringify(msg));
    } catch (e) {
      // socket is closing; ignore
    }
  }

  _sendError(id, message) {
    this._send(id, { t: "error", message });
  }

  _roomWire(code) {
    const room = this.rooms.get(code);
    if (!room) return null;
    const players = [];
    for (const pid of room.players) {
      const c = this.clients.get(pid);
      if (!c) continue;
      players.push({
        id: pid,
        name: c.name,
        char: c.char,
        host: pid === room.host,
        ready: !!c.ready,
      });
    }
    return {
      code,
      host: room.host,
      started: !!room.started,
      ended: !!room.ended,
      mode: cleanMode(room.mode),
      max: MAX_PLAYERS,
      players,
    };
  }

  _roomsWire() {
    const out = [];
    for (const code of this.rooms.keys()) {
      const room = this.rooms.get(code);
      if (room.started) continue;
      const wire = this._roomWire(code);
      if (!wire) continue;
      let hostName = "Host";
      for (const p of wire.players) {
        if (p.host) {
          hostName = p.name;
          break;
        }
      }
      out.push({
        code,
        host: hostName,
        players: wire.players.length,
        max: MAX_PLAYERS,
      });
    }
    return out;
  }

  _broadcastRoom(code) {
    const wire = this._roomWire(code);
    if (!wire) return;
    for (const pid of this.rooms.get(code).players) {
      this._send(pid, { t: "room", room: wire });
    }
  }

  _broadcastRooms() {
    const rooms = this._roomsWire();
    for (const id of this.clients.keys()) {
      if (this.clients.get(id).room === "") this._send(id, { t: "rooms", rooms });
    }
  }

  _handle(id, msg) {
    const c = this.clients.get(id);
    if (!c) return;
    const t = String(msg.t ?? "");
    switch (t) {
      case "ping":
        this._send(id, { t: "pong" });
        break;
      case "list":
        this._send(id, { t: "rooms", rooms: this._roomsWire() });
        break;
      case "create":
        if (c.room !== "") {
          this._sendError(id, "Already in a room");
          return;
        }
        c.name = cleanName(msg.name ?? "Player");
        c.char = cleanChar(msg.char ?? "cyt");
        c.ready = true;
        this._save(c);
        this._createRoom(id, cleanMode(msg.mode ?? "br"));
        break;
      case "join":
        if (c.room !== "") {
          this._sendError(id, "Already in a room");
          return;
        }
        c.name = cleanName(msg.name ?? "Player");
        c.char = cleanChar(msg.char ?? "cyt");
        c.ready = false;
        this._joinRoom(id, String(msg.code ?? "").toUpperCase());
        break;
      case "leave":
        if (c.room === "") {
          this._send(id, { t: "left", reason: "You are not in a room" });
          return;
        }
        this._leaveRoom(id, "You left the room");
        break;
      case "ready":
        if (c.room === "") return;
        c.ready = !!msg.ready;
        this._save(c);
        this._broadcastRoom(c.room);
        break;
      case "char":
        c.char = cleanChar(msg.char ?? "cyt");
        this._save(c);
        if (c.room !== "") this._broadcastRoom(c.room);
        break;
      case "mode":
        this._setRoomMode(id, cleanMode(msg.mode ?? "br"));
        break;
      case "start":
        this._startRoom(id);
        break;
      case "ended":
        this._endRoom(id);
        break;
      case "game":
        this._relayGame(id, msg);
        break;
      case "rtc":
        this._relayRtc(id, msg);
        break;
      default:
        this._sendError(id, "Unknown message type: " + t);
    }
  }

  // --- rooms ---------------------------------------------------------------

  _newCode() {
    for (let attempt = 0; attempt < 200; attempt++) {
      const code = newCode();
      if (!this.rooms.has(code)) return code;
    }
    return "ROOM" + String(Date.now() % 100).padStart(2, "0");
  }

  _createRoom(hostId, mode = "br") {
    const code = this._newCode();
    this.rooms.set(code, {
      code,
      host: hostId,
      started: false,
      mode: cleanMode(mode),
      players: [hostId],
    });
    this.clients.get(hostId).room = code;
    this._saveRoom(code);
    this._broadcastRoom(code);
    this._broadcastRooms();
  }

  _setRoomMode(id, mode) {
    const c = this.clients.get(id);
    if (!c || c.room === "") return;
    const room = this.rooms.get(c.room);
    if (!room || room.host !== id || room.started) return;
    room.mode = cleanMode(mode);
    this._saveRoom(c.room);
    this._broadcastRoom(c.room);
    this._broadcastRooms();
  }

  _joinRoom(id, rawCode) {
    let code = rawCode.trim();
    if (code === "") {
      const open = [];
      for (const k of this.rooms.keys()) {
        const r = this.rooms.get(k);
        if (!r.started && !r.ended && r.players.length < MAX_PLAYERS) open.push(k);
      }
      if (open.length === 1) code = open[0];
      else if (open.length === 0) {
        this._sendError(id, "No open room on that server");
        return;
      } else {
        this._sendError(id, "Type the room code (" + open.length + " open rooms)");
        return;
      }
    }
    if (!this.rooms.has(code)) {
      this._sendError(id, "Room " + code + " not found");
      return;
    }
    const room = this.rooms.get(code);
    if (room.ended) {
      this._sendError(id, "Room " + code + " has ended");
      return;
    }
    if (room.started) {
      this._sendError(id, "Room " + code + " already started");
      return;
    }
    if (room.players.length >= MAX_PLAYERS) {
      this._sendError(id, "Room " + code + " is full");
      return;
    }
    room.players.push(id);
    this.clients.get(id).room = code;
    this._saveRoom(code);
    this._broadcastRoom(code);
    this._broadcastRooms();
  }

  _leaveRoom(id, reason) {
    const c = this.clients.get(id);
    if (!c) return;
    const code = c.room;
    if (code === "" || !this.rooms.has(code)) {
      c.room = "";
      this._save(c);
      return;
    }
    const room = this.rooms.get(code);
    const wasHost = room.host === id;
    room.players = room.players.filter((pid) => pid !== id);
    c.room = "";
    c.ready = false;
    this._save(c);
    this._send(id, { t: "left", reason });
    if (wasHost) {
      // No host migration: the room closes and every remaining player is told
      // the room master left with a dedicated event (client shows a popup and
      // returns to the main menu) instead of a plain "left".
      const hostName = c.name;
      for (const pid of room.players) {
        const p = this.clients.get(pid);
        if (!p) continue;
        p.room = "";
        p.ready = false;
        this._save(p);
        this._send(pid, { t: "room_closed", reason: "Room master left", name: hostName });
      }
      this.rooms.delete(code);
    } else if (room.players.length === 0) {
      this.rooms.delete(code);
    } else {
      this._broadcastRoom(code);
    }
    this._broadcastRooms();
  }

  _startRoom(id) {
    const c = this.clients.get(id);
    const code = c ? c.room : "";
    if (code === "" || !this.rooms.has(code)) {
      this._sendError(id, "You are not in a room");
      return;
    }
    const room = this.rooms.get(code);
    if (room.host !== id) {
      this._sendError(id, "Only the host can start the game");
      return;
    }
    if (room.started) return;
    const notReady = [];
    for (const pid of room.players) {
      const p = this.clients.get(pid);
      if (p && !p.ready) notReady.push(p.name);
    }
    if (notReady.length > 0) {
      this._sendError(id, "Waiting for " + notReady.join(", ") + " to be ready");
      return;
    }
    room.started = true;
    this._saveRoom(code);
    const wire = this._roomWire(code);
    for (const pid of room.players) this._send(pid, { t: "started", room: wire });
    this._broadcastRooms();
  }

  // Host only: the match just ended on the end screen. The room stays joined
  // and started=true (unlisted, closed to joins); it is only marked ended.
  // Players on the end screen leave with a normal `leave`: a guest leaving
  // keeps the room for the host + remaining players, the room master leaving
  // closes it with room_closed. The room is deleted when the last player goes.
  _endRoom(id) {
    const c = this.clients.get(id);
    const code = c ? c.room : "";
    if (code === "" || !this.rooms.has(code)) return;
    const room = this.rooms.get(code);
    if (room.host !== id || !room.started || room.ended) return;
    room.ended = true;
    this._saveRoom(code);
    this._broadcastRoom(code);
  }

  _relayGame(id, msg) {
    const c = this.clients.get(id);
    const code = c ? c.room : "";
    if (code === "" || !this.rooms.has(code) || !this.rooms.get(code).started) return;
    const data = msg.d ?? {};
    for (const pid of this.rooms.get(code).players) {
      if (pid === id) continue;
      this._send(pid, { t: "game", from: id, d: data });
    }
  }

  // Signaling relay (WebRTC + host-authoritative in-game reports): only
  // between two connected members of the same STARTED room.
  _relayRtc(id, msg) {
    const c = this.clients.get(id);
    const to = Number(msg.to ?? 0);
    if (!c || !to || to === id) return;
    const code = c.room;
    if (code === "" || !this.rooms.has(code) || !this.rooms.get(code).started) return;
    const target = this.clients.get(to);
    if (!target || target.room !== code) return;
    this._send(to, { t: "rtc", from: id, d: msg.d ?? {} });
  }

  // --- websocket lifecycle -------------------------------------------------

  async fetch(request) {
    const upgrade = (request.headers.get("Upgrade") || "").toLowerCase();
    if (upgrade !== "websocket") {
      const url = new URL(request.url);
      return Response.json({
        ok: true,
        name: "novaha-room-server",
        ver: PROTOCOL_VERSION,
        ws: "wss://" + url.host + "/",
      });
    }
    this._sync();
    const pair = new WebSocketPair();
    const [client, server] = Object.values(pair);
    const id = this.nextId++;
    server.serializeAttachment({
      id,
      name: "Player",
      char: "cyt",
      ready: false,
      room: "",
      host: 0,
      started: false,
    });
    this.ctx.acceptWebSocket(server);
    this.clients.set(id, {
      id,
      ws: server,
      name: "Player",
      char: "cyt",
      ready: false,
      room: "",
    });
    this._send(id, { t: "welcome", id, ver: PROTOCOL_VERSION });
    this._send(id, { t: "rooms", rooms: this._roomsWire() });
    return new Response(null, { status: 101, webSocket: client });
  }

  async webSocketMessage(ws, message) {
    this._sync();
    const att = ws.deserializeAttachment();
    const id = att ? Number(att.id) || 0 : 0;
    if (!id || !this.clients.has(id)) return;
    let text;
    if (typeof message === "string") {
      text = message;
    } else {
      try {
        text = new TextDecoder().decode(message);
      } catch (e) {
        this._send(id, { t: "error", message: "Bad packet" });
        return;
      }
    }
    let msg;
    try {
      msg = JSON.parse(text);
    } catch (e) {
      this._sendError(id, "Bad packet");
      return;
    }
    if (!msg || typeof msg !== "object" || Array.isArray(msg)) {
      this._sendError(id, "Bad packet");
      return;
    }
    this._handle(id, msg);
  }

  async webSocketClose(ws, code, reason, wasClean) {
    this._sync();
    const att = ws.deserializeAttachment();
    const id = att ? Number(att.id) || 0 : 0;
    if (!id || !this.clients.has(id)) return;
    if (this.clients.get(id).room !== "") this._leaveRoom(id, "disconnected");
    this.clients.delete(id);
  }

  async webSocketError(ws, error) {
    try {
      await this.webSocketClose(ws, 1011, "error", false);
    } catch (e) {
      // ignore
    }
  }
}

export default {
  async fetch(request, env) {
    const url = new URL(request.url);
    const upgrade = (request.headers.get("Upgrade") || "").toLowerCase();
    if (upgrade === "websocket") {
      const id = env.ROOM_HUB.idFromName("hub");
      return env.ROOM_HUB.get(id).fetch(request);
    }
    if (url.pathname === "/" || url.pathname === "/health") {
      return Response.json({
        ok: true,
        name: "novaha-room-server",
        ver: PROTOCOL_VERSION,
        ws: "wss://" + url.host + "/",
      });
    }
    return new Response("Not found", { status: 404 });
  },
};
