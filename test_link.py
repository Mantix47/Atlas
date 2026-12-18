import asyncio
from unittest.mock import AsyncMock, call
from atlas_link import relay

async def test():
    for data, expected in [
        (b"idle\n", []),
        (b"0 1\n0 1\n2 3\nidle\n", [call.set(0,1),call.set(2,3),call.clear()]),
        (b"-2 -3\n", [call.set(-2,-3),call.clear()]),
        (b"0 0\nnan 0\n", [call.set(0,0),call.clear()])
    ]:
        reader = asyncio.StreamReader()
        reader.feed_data(data)
        reader.feed_eof()
        sim = AsyncMock()
        try:
            await relay(reader,sim)
            assert b"nan" not in data
        except ValueError:
            assert b"nan" in data
        assert sim.mock_calls == expected
    print("4 relay tests passed")

asyncio.run(test())
