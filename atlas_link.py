"""Atlas Link for local developer testing on one trusted iPhone."""
import asyncio
import argparse
import sys

async def relay(reader, service):
    previous = None
    try:
        while True:
            line = await asyncio.wait_for(reader.readline(), 4)
            if not line:
                break
            if line == b"idle\n":
                if previous is not None:
                    await service.clear()
                    previous = None
                    print("Simulation stopped.")
                continue
            x, y = map(float, line.split())
            if not (-90 <= x <= 90 and -180 <= y <= 180):
                raise ValueError("Invalid coordinate.")
            if previous != (x, y):
                first = previous is None
                previous = (x, y)
                await service.set(x, y)
                if first:
                    print("Sent a simulated location. Check Maps on your phone.")
    finally:
        if previous is not None:
            await asyncio.wait_for(service.clear(), 5)
            print("Clear command sent.")

async def main(clear):
    from pymobiledevice3.usbmux import list_devices
    from pymobiledevice3.tunneld.api import get_tunneld_device_by_udid
    from pymobiledevice3.services.dvt.instruments.dvt_provider import DvtProvider
    from pymobiledevice3.services.dvt.instruments.location_simulation import LocationSimulation
    devices = [d for d in await list_devices() if d.is_usb]
    if len(devices) != 1:
        raise RuntimeError("Connect exactly one unlocked, trusted iPhone by USB.")
    device = devices[0]
    rsd = await get_tunneld_device_by_udid(device.serial)
    if not rsd:
        raise RuntimeError("No developer tunnel. Start the USB tunnel and check Developer Mode.")
    try:
        async with DvtProvider(rsd) as dvt, LocationSimulation(dvt) as sim:
            if clear:
                await sim.clear()
                print("Clear command sent.")
                return
            code = input("Atlas Settings > Enable USB link. Enter the 8-digit code: ").strip()
            if not (code.isascii() and code.isdigit() and len(code) == 8):
                raise ValueError("Expected eight digits.")
            sock = await device.connect(49172)
            reader, writer = await asyncio.open_connection(sock=sock, limit=128)
            try:
                writer.write((code+"\n").encode())
                await writer.drain()
                print("Keep Atlas open. Tap Teleport or Play. Ctrl+C to end.")
                await relay(reader, sim)
            finally:
                writer.close()
                await writer.wait_closed()
    finally:
        await rsd.close()

if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--clear", action="store_true")
    args = parser.parse_args()
    try:
        asyncio.run(main(args.clear))
    except KeyboardInterrupt:
        print("Session ended. Verify location or run again with --clear.")
    except Exception as error:
        sys.exit(f"Atlas Link: {type(error).__name__}: {error}. Check USB, trust and tunnel; use --clear if needed.")
