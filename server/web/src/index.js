// NovaHa Web build host: streams the Godot Web export out of R2.
//
// Why a Worker instead of Pages / static assets: Cloudflare caps a single
// static asset at 25 MiB on every plan, and the Godot export is ~92 MB
// (index.pck) + ~32 MB (index.wasm). R2 has no such per-file limit and free
// egress, so the build files live in the `novaha-web` bucket and this Worker
// serves them with ETags, conditional requests and byte ranges.
//
// Layout of the bucket (uploaded by tools/release_web.ps1 -Backend cloudflare):
//   index.html, index.js, index.wasm, index.pck, index.png, ... (flat)
//
// Routes:
//   GET /            -> index.html
//   GET /<file>      -> that object
//   HEAD supported; If-None-Match -> 304; Range: bytes=a-b -> 206

const MIME = {
	html: "text/html; charset=utf-8",
	htm: "text/html; charset=utf-8",
	js: "text/javascript; charset=utf-8",
	mjs: "text/javascript; charset=utf-8",
	css: "text/css; charset=utf-8",
	json: "application/json; charset=utf-8",
	pck: "application/octet-stream",
	wasm: "application/wasm",
	png: "image/png",
	jpg: "image/jpeg",
	jpeg: "image/jpeg",
	svg: "image/svg+xml",
	ico: "image/x-icon",
	txt: "text/plain; charset=utf-8",
};

function contentType(key) {
	const dot = key.lastIndexOf(".");
	const ext = dot >= 0 ? key.slice(dot + 1).toLowerCase() : "";
	return MIME[ext] || "application/octet-stream";
}

function notFound() {
	return new Response("Not Found", {
		status: 404,
		headers: { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store" },
	});
}

// Parses a single "bytes=start-end" range. Returns null when absent/invalid.
function parseRange(header, size) {
	if (!header) return null;
	const m = /^bytes=(\d*)-(\d*)$/.exec(header.trim());
	if (!m) return null;
	let start;
	let end;
	if (m[1] === "" && m[2] === "") return null;
	if (m[1] === "") {
		// Suffix range: last N bytes.
		const len = Number(m[2]);
		if (!Number.isFinite(len) || len <= 0) return null;
		start = Math.max(0, size - len);
		end = size - 1;
	} else {
		start = Number(m[1]);
		end = m[2] === "" ? size - 1 : Number(m[2]);
	}
	if (!Number.isFinite(start) || !Number.isFinite(end)) return null;
	if (start > end || start >= size) return "unsatisfiable";
	if (end >= size) end = size - 1;
	return { start, end };
}

export default {
	async fetch(request, env) {
		const url = new URL(request.url);
		if (request.method !== "GET" && request.method !== "HEAD") {
			return new Response("Method Not Allowed", {
				status: 405,
				headers: { Allow: "GET, HEAD", "Content-Type": "text/plain; charset=utf-8" },
			});
		}

		let key;
		try {
			key = decodeURIComponent(url.pathname).replace(/^\/+/, "");
		} catch {
			return notFound();
		}
		if (key === "") key = "index.html";
		if (key.includes("..") || key.includes("\\") || key.includes("\0")) return notFound();

		let range = null;
		try {
			const head = await env.ASSETS.head(key);
			if (head === null) return notFound();
			const size = head.size;
			const parsed = parseRange(request.headers.get("Range"), size);
			if (parsed === "unsatisfiable") {
				return new Response("Range Not Satisfiable", {
					status: 416,
					headers: { "Content-Range": `bytes */${size}`, "Content-Type": "text/plain; charset=utf-8" },
				});
			}
			range = parsed;

			const headers = new Headers();
			headers.set("Content-Type", contentType(key));
			headers.set("ETag", head.httpEtag);
			headers.set("Cache-Control", "no-cache");
			headers.set("Accept-Ranges", "bytes");
			headers.set("X-Content-Type-Options", "nosniff");
			headers.set("Access-Control-Allow-Origin", "*");

			// Conditional request: the browser keeps the old file and only
			// revalidates. A new build changes the ETag -> full download.
			// Tolerate weak validators and proxies that strip the quotes.
			const inm = request.headers.get("If-None-Match");
			const norm = (v) => String(v).trim().replace(/^W\//, "").replace(/^"|"$/g, "");
			if (inm && norm(inm) === norm(head.httpEtag)) {
				headers.set("Content-Length", "0");
				return new Response(null, { status: 304, headers });
			}

			if (range !== null) {
				const length = range.end - range.start + 1;
				headers.set("Content-Range", `bytes ${range.start}-${range.end}/${size}`);
				headers.set("Content-Length", String(length));
				if (request.method === "HEAD") return new Response(null, { status: 206, headers });
				const part = await env.ASSETS.get(key, { range: { offset: range.start, length } });
				if (part === null) return notFound();
				return new Response(part.body, { status: 206, headers });
			}

			headers.set("Content-Length", String(size));
			if (request.method === "HEAD") return new Response(null, { status: 200, headers });
			const obj = await env.ASSETS.get(key);
			if (obj === null) return notFound();
			return new Response(obj.body, { status: 200, headers });
		} catch (err) {
			return new Response("Object store error: " + (err && err.message ? err.message : String(err)), {
				status: 500,
				headers: { "Content-Type": "text/plain; charset=utf-8", "Cache-Control": "no-store" },
			});
		}
	},
};
