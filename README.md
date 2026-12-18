# Atlas Local

Explore maps, plan journeys and test simulated positions on your own iPhone. Atlas Local includes its own local developer tunnel and pairs directly on iOS 27. Pairing stays in the iPhone Keychain. No pairing file import is required.

## Setup

1. Sign Atlas and AtlasTunnel with provisioning profiles that allow Network Extensions (packet tunnel provider). Keep the embedded extensions intact. Free Personal Team signing cannot run the built-in tunnel.
2. Enable Developer Mode. In Atlas Settings, choose Pair on this iPhone. Authorize pairing in iOS Settings on a trusted network. This may replace an earlier developer pairing.
3. Connect Atlas Local and approve the VPN profile. Only the local developer address is routed. Connecting may interrupt an existing VPN.
4. Pick a target and tap Teleport. Verify the result in Maps. Stop the simulation before disconnecting.

This experimental build requires device testing. Apps may identify or ignore simulated readings.
