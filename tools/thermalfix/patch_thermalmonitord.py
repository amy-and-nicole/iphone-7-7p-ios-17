#!/usr/bin/env python3
# Patch iPadOS 17.7 (21H16) thermalmonitord so the iPhone 7 / 7 Plus boards get a product object.
# thermalmonitord hashes hw.model and switches on the code to pick a per-board "tm<md5(board)>" product class
# (ThermalManager -createNewProduct:). No case exists for D101AP/D111AP/D10AP/D11AP, so the product stays nil and
# nothing product-side runs: no thermal mitigation, no contextual clamp, no batteryHealth p0Threshold/UPOAware
# notify values (Settings > Battery Health stays empty). Fix: the two switch leaves those codes end in now branch,
# on no-match, to the J120 (iPad Pro 2 12.9) case block, whose adr is retargeted at the superclass slot of
# tm1999e1... (J171), i.e. CommonProduct. CommonProduct is the generic product: everything comes from the plist.
# usage: patch_thermalmonitord.py <in> <out>
import struct, sys
b = bytearray(open(sys.argv[1], 'rb').read())
BASE = 0x100000000
def get(va): return struct.unpack_from('<I', b, va - BASE)[0]
def put(va, old, new):
    assert get(va) == old, f'{va:#x}: {get(va):#010x} != {old:#010x} (not stock 21H16 thermalmonitord?)'
    struct.pack_into('<I', b, va - BASE, new)
def adr(pc, rd, tgt):
    off = tgt - pc; assert -(1 << 20) <= off < (1 << 20)
    return 0x10000000 | ((off & 3) << 29) | (((off >> 2) & 0x7ffff) << 5) | rd
def bcond(pc, cond, tgt):
    off = (tgt - pc) >> 2; return 0x54000000 | ((off & 0x7ffff) << 5) | cond
CASE = 0x100013e4c          # J120 case: adr x8, classref; nop; b 0x100013f5c (alloc + initProduct:)
SUPER = 0x1000985e0         # tm1999e121298b648399d013196e64b976 (J171) class +8 = superclass = CommonProduct
assert b[0x62c6e:0x62c90] == b'tm1999e121298b648399d013196e64b976'
put(CASE, adr(CASE, 8, 0x100084728), adr(CASE, 8, SUPER))
put(0x1000138bc, bcond(0x1000138bc, 1, 0x100013f70), bcond(0x1000138bc, 1, CASE))   # leaf of D101AP/D111AP
put(0x1000135ec, bcond(0x1000135ec, 1, 0x100013f70), bcond(0x1000135ec, 1, CASE))   # leaf of D10AP/D11AP
open(sys.argv[2], 'wb').write(b)
print('patched', sys.argv[2])
