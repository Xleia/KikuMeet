import unittest, struct
from validate_ipa import verify_macho

def macho(platform=2, cpu=0x0100000c, minos=26<<16, signed=False):
    cmd=struct.pack('<6I',0x32,24,platform,minos,26<<16,0)
    if signed: cmd+=struct.pack('<4I',0x1d,16,0,0)
    return struct.pack('<8I',0xfeedfacf,cpu,0,2,2 if signed else 1,len(cmd),0,0)+cmd

class ValidatorTests(unittest.TestCase):
    def test_device_header(self): self.assertIn('iOS device',verify_macho(macho()))
    def test_reject_sim_arm64(self):
        with self.assertRaises(ValueError): verify_macho(macho(platform=7))
    def test_reject_x86(self):
        with self.assertRaises(ValueError): verify_macho(macho(cpu=0x01000007))
    def test_reject_signed(self):
        with self.assertRaises(ValueError): verify_macho(macho(signed=True))
    def test_reject_old_target(self):
        with self.assertRaises(ValueError): verify_macho(macho(minos=25<<16))
    def test_reject_truncated(self):
        with self.assertRaises(ValueError): verify_macho(macho()[:-1])
