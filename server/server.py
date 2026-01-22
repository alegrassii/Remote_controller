"""
Server TCP asincrono con TLS (self-signed), pairing PIN -> token persistente,
controllo mouse/keyboard via pyautogui, rate limiting per client e logging.
Line-delimited JSON protocol.
"""

import asyncio
import json
import logging
import ssl
import sqlite3
import uuid
import secrets
import time
from typing import Optional
import pyautogui

# --- Configurazione ---
HOST = "127.0.0.1"   # 0.0.0.0 per ascoltare tutte le interfacce; usare 127.0.0.1 per solo locale
PORT = 5000

CERTFILE = "server_cert.pem"
KEYFILE = "server_key.pem"

DBFILE = "devices.db"
PIN_TTL_SECONDS = 300        # PIN valido per 5 minuti
RATE_LIMIT_PER_SEC = 30      # max messaggi per secondo per token (semplice)
MAX_MSG_LEN = 4096

# --- Logging ---
logging.basicConfig(level=logging.INFO, format="%(asctime)s [%(levelname)s] %(message)s")


# --- DB helper (sqlite semplice) ---
def init_db():
    conn = sqlite3.connect(DBFILE)
    c = conn.cursor()
    c.execute("""
    CREATE TABLE IF NOT EXISTS devices (
        id TEXT PRIMARY KEY,
        token TEXT UNIQUE,
        name TEXT,
        created_at INTEGER
    )
    """)
    c.execute("""
    CREATE TABLE IF NOT EXISTS pins (
        pin TEXT PRIMARY KEY,
        created_at INTEGER
    )
    """)
    conn.commit()
    conn.close()


def store_token(device_id: str, token: str, name: Optional[str] = None):
    conn = sqlite3.connect(DBFILE)
    c = conn.cursor()
    c.execute("INSERT OR REPLACE INTO devices (id, token, name, created_at) VALUES (?, ?, ?, ?)",
              (device_id, token, name or "", int(time.time())))
    conn.commit()
    conn.close()


def lookup_token(token: str) -> Optional[str]:
    conn = sqlite3.connect(DBFILE)
    c = conn.cursor()
    c.execute("SELECT id FROM devices WHERE token = ?", (token,))
    row = c.fetchone()
    conn.close()
    return row[0] if row else None


def add_pin(pin: str):
    conn = sqlite3.connect(DBFILE)
    c = conn.cursor()
    c.execute("INSERT OR REPLACE INTO pins (pin, created_at) VALUES (?, ?)", (pin, int(time.time())))
    conn.commit()
    conn.close()


def consume_pin(pin: str) -> bool:
    conn = sqlite3.connect(DBFILE)
    c = conn.cursor()
    c.execute("SELECT created_at FROM pins WHERE pin = ?", (pin,))
    row = c.fetchone()
    if not row:
        conn.close()
        return False
    created = row[0]
    if int(time.time()) - created > PIN_TTL_SECONDS:
        # PIN scaduto: cancellalo
        c.execute("DELETE FROM pins WHERE pin = ?", (pin,))
        conn.commit()
        conn.close()
        return False
    # PIN valido: cancellalo e OK
    c.execute("DELETE FROM pins WHERE pin = ?", (pin,))
    conn.commit()
    conn.close()
    return True


# --- Rate limiter semplice per token ---
class RateLimiter:
    def __init__(self, rate_per_sec=RATE_LIMIT_PER_SEC):
        self.rate = rate_per_sec
        self.clients = {}  # token -> (last_ts, tokens_left)

    def allow(self, token):
        now = time.time()
        last, left = self.clients.get(token, (now, self.rate))
        # refill
        elapsed = now - last
        refill = elapsed * self.rate
        left = min(self.rate, left + refill)
        if left < 1:
            # not allowed
            self.clients[token] = (now, left)
            return False
        # consume 1
        left -= 1
        self.clients[token] = (now, left)
        return True


rate_limiter = RateLimiter()


# --- Command handler ---
async def handle_command(data: dict):
    """
    data: dict contenente il comando
    """
    cmd = data.get("cmd")
    if cmd == "move":
        dx = int(data.get("dx", 0))
        dy = int(data.get("dy", 0))
        pyautogui.moveRel(dx, dy)
    elif cmd == "click":
        btn = data.get("button", "left")
        pyautogui.click(button=btn)
    elif cmd == "keypress":
        key = data.get("key")
        if key:
            pyautogui.press(key)
    elif cmd == "scroll":
        amount = int(data.get("amount", 0))
        pyautogui.scroll(amount)
    else:
        logging.warning(f"Comando sconosciuto: {cmd}")


# --- Client handler ---
async def handle_client(reader: asyncio.StreamReader, writer: asyncio.StreamWriter):
    peer = writer.get_extra_info("peername")
    logging.info(f"Connessione da {peer}")

    token_authenticated = None  # token string se autenticato
    try:
        while True:
            raw = await reader.readline()
            if not raw:
                break
            if len(raw) > MAX_MSG_LEN:
                logging.warning("Messaggio troppo lungo, chiudo connessione")
                break

            try:
                msg = raw.decode().strip()
                data = json.loads(msg)
            except Exception:
                logging.warning("JSON non valido ricevuto")
                continue

            # --- pairing richiesta ---
            if data.get("cmd") == "pair":
                pin = data.get("pin")
                name = data.get("name", "unknown")
                if not pin:
                    await send_json(writer, {"status": "error", "reason": "missing_pin"})
                    continue
                if not consume_pin(pin):
                    await send_json(writer, {"status": "error", "reason": "invalid_or_expired_pin"})
                    continue
                # PIN valido: genera token e salva
                token = secrets.token_hex(24)
                device_id = str(uuid.uuid4())
                store_token(device_id, token, name)
                logging.info(f"Pairing OK: device={device_id} name={name}")
                await send_json(writer, {"status": "ok", "token": token})
                token_authenticated = token
                continue

            # --- fornisce un token per operazioni successive ---
            token = data.get("token")
            if not token:
                await send_json(writer, {"status": "error", "reason": "missing_token"})
                continue
            # verifica token
            device_id = lookup_token(token)
            if not device_id:
                await send_json(writer, {"status": "error", "reason": "invalid_token"})
                continue

            # rate-limiter
            if not rate_limiter.allow(token):
                await send_json(writer, {"status": "error", "reason": "rate_limited"})
                continue

            # esegui comando (tutto ciò che non sia pairing)
            try:
                await handle_command(data)
                # opzionale: rispondi con ack
                await send_json(writer, {"status": "ok"})
            except Exception as e:
                logging.exception("Errore eseguendo comando")
                await send_json(writer, {"status": "error", "reason": "execution_failed", "detail": str(e)})

    except Exception as e:
        logging.exception("Errore client")
    finally:
        try:
            writer.close()
            await writer.wait_closed()
        except Exception:
            pass
        logging.info(f"Connessione chiusa {peer}")


async def send_json(writer: asyncio.StreamWriter, obj: dict):
    raw = (json.dumps(obj) + "\n").encode()
    writer.write(raw)
    await writer.drain()


# --- Utility: genera PIN temporaneo e lo stampa (admin) ---
def generate_pin():
    pin = "".join(secrets.choice("0123456789") for _ in range(6))
    add_pin(pin)
    logging.info(f"PIN generato (valido {PIN_TTL_SECONDS}s): {pin}")
    return pin


# --- Main server startup (con TLS) ---
async def main():
    init_db()

    # Mostra un PIN amministrativo in console per pairing manuale
    generate_pin()

    # configura contesto SSL
    ssl_ctx = ssl.create_default_context(ssl.Purpose.CLIENT_AUTH)
    try:
        ssl_ctx.load_cert_chain(certfile=CERTFILE, keyfile=KEYFILE)
    except Exception as e:
        logging.error("Impossibile caricare certificato. Genera cert e riprova.")
        raise

    server = await asyncio.start_server(handle_client, HOST, PORT, ssl=ssl_ctx)
    addrs = ", ".join(str(sock.getsockname()) for sock in server.sockets)
    logging.info(f"Server TLS attivo su: {addrs}")

    async with server:
        await server.serve_forever()


if __name__ == "__main__":
    try:
        asyncio.run(main())
    except KeyboardInterrupt:
        logging.info("Server terminato manualmente")

'''
1) fai partire il server
2) fai partire flutter
3) adb reverse tcp:5000 tcp:5000

problemi
1) il cursore del mouse è lento
2) fa click in automatico dopo il movimento del mouse
'''