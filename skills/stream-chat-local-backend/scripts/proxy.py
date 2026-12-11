#!/usr/bin/env python3
"""One local address for the SDK: WebSocket upgrades go to the WebSocket server, the rest to the API.

The combined chat server answers REST on 3030 and the WebSocket on 8800 (where REST bodies are
refused), but the iOS SDK takes a single host and port for both. Each connection is routed by
its first request: one that asks for `Upgrade: websocket` goes to the WebSocket port, anything
else to the API port. Standard library only.

    proxy.py [--port 3031] [--api 3030] [--ws 8800]
"""

import argparse
import asyncio

HOST = "127.0.0.1"


async def pipe(reader, writer):
    try:
        while data := await reader.read(65536):
            writer.write(data)
            await writer.drain()
    except (ConnectionError, asyncio.CancelledError):
        pass
    finally:
        try:
            writer.close()
        except Exception:
            pass


async def handle(client_reader, client_writer, api_port, ws_port):
    try:
        head = await client_reader.readuntil(b"\r\n\r\n")
    except (asyncio.IncompleteReadError, asyncio.LimitOverrunError, ConnectionError):
        client_writer.close()
        return
    is_ws = b"upgrade: websocket" in head.lower()
    port = ws_port if is_ws else api_port
    try:
        up_reader, up_writer = await asyncio.open_connection(HOST, port)
    except OSError:
        client_writer.write(b"HTTP/1.1 502 Bad Gateway\r\nContent-Length: 0\r\nConnection: close\r\n\r\n")
        await client_writer.drain()
        client_writer.close()
        return
    first_line = head.split(b"\r\n", 1)[0].decode(errors="replace")
    print(f"{'ws ' if is_ws else 'api'} -> :{port}  {first_line[:120]}", flush=True)
    up_writer.write(head)
    await up_writer.drain()
    await asyncio.gather(pipe(client_reader, up_writer), pipe(up_reader, client_writer))


async def main():
    parser = argparse.ArgumentParser(description=__doc__.splitlines()[0])
    parser.add_argument("--port", type=int, default=3031, help="port the app connects to")
    parser.add_argument("--api", type=int, default=3030, help="the chat API port")
    parser.add_argument("--ws", type=int, default=8800, help="the chat WebSocket port")
    args = parser.parse_args()
    server = await asyncio.start_server(
        lambda r, w: handle(r, w, args.api, args.ws), HOST, args.port, limit=1 << 20
    )
    print(f"Proxy on http://{HOST}:{args.port}: WebSocket -> :{args.ws}, everything else -> :{args.api}", flush=True)
    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        pass
