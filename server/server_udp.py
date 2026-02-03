import socket
import struct
import pyautogui

sock = socket.socket(socket.AF_INET, socket.SOCK_DGRAM)
sock.bind(("0.0.0.0", 5001))

print("UDP input server attivo su porta 5001")

while True:
    data, addr = sock.recvfrom(32)
    t = data[0]

    if t == 0x01:  # MOVE
        dx, dy = struct.unpack_from("<hh", data, 1)
        pyautogui.moveRel(dx, dy)

    elif t == 0x02:  # CLICK
        pyautogui.click(button="left")
