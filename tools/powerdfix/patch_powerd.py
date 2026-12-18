# patch_powerd.py <stock 17.7 powerd> <out>: powerd's battery-health code looks the battery up with
# IOServiceMatching("AppleSmartBattery"); the iPhone 7's battery is AppleARMPMUCharger (an IOPMPowerSource), so it finds
# nothing and reads NominalChargeCapacity/DesignCapacity as 0. Rewrites the one "AppleSmartBattery" C string to
# "IOPMPowerSource" (null padded). Re-sign afterwards with the stock entitlements.
import sys
d = bytearray(open(sys.argv[1], 'rb').read())
old = b'\0AppleSmartBattery\0'
assert d.count(old) == 1, 'expected exactly one AppleSmartBattery C string'
i = d.find(old) + 1
d[i:i+18] = b'IOPMPowerSource'.ljust(18, b'\0')
open(sys.argv[2], 'wb').write(d)
print('patched at file offset 0x%x' % i)
