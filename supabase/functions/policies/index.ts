import documents from "./documents.json" with { type: "json" };

const files = new Map(Object.entries(documents));

Deno.serve((request) => {
  if (request.method !== "GET" && request.method !== "HEAD") {
    return new Response(null, { status: 405, headers: { Allow: "GET, HEAD" } });
  }

  const path = new URL(request.url).pathname;
  const encoded = files.get(path);
  if (!encoded) return new Response(null, { status: 404 });

  const bytes = Uint8Array.from(atob(encoded), (character) => character.charCodeAt(0));
  const headers = {
    "Content-Type": "application/pdf",
    "Content-Disposition": "inline",
    "Content-Length": String(bytes.length),
    "Cache-Control": "public, max-age=300",
  };
  return new Response(request.method === "HEAD" ? null : bytes, { headers });
});
