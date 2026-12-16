const http = require("http");

const port = Number(process.env.PORT) || 3000;
const html = "<!doctype html><html><head><meta charset=\"utf-8\"><title>about:blank</title></head><body></body></html>\n";

const server = http.createServer((req, res) => {
  res.writeHead(200, { "Content-Type": "text/html; charset=utf-8" });
  res.end(html);
});

server.listen(port, "0.0.0.0", () => {
  console.log(`Dummy server listening on http://0.0.0.0:${port}`);
});
