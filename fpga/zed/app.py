# SPDX-License-Identifier: Apache-2.0
"""Build the ZedBoard program from build/zed/zed.xsa.      vitis -s fpga/zed/app.py

Starts from an empty workspace every time, so it can never pair new software with an old
platform. Result: build/zed_vitis/pemu/build/pemu.elf
"""
import glob
import os
import shutil
import sys

import vitis

HERE = os.path.dirname(os.path.abspath(sys.argv[0] if "__file__" not in globals() else __file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
if not os.path.exists(os.path.join(ROOT, "host", "pemu.c")):
    ROOT = os.getcwd()                      # started from the repo root
XSA = os.path.join(ROOT, "build", "zed", "zed.xsa")
WS = os.path.join(ROOT, "build", "zed_vitis")
CPU = "ps7_cortexa9_0"
DOMAIN = "standalone_" + CPU
FILES = ["pemu.c", "pemu.h", "noc_demo.c", "noc_demo.h", "programs.h", "zed_main.c"]

if not os.path.exists(XSA):
    sys.exit("No " + XSA + ". Run fpga/zed/build.tcl in Vivado first.")
shutil.rmtree(WS, ignore_errors=True)
os.makedirs(WS)

client = vitis.create_client()
try:
    client.set_workspace(path=WS)
    platform = client.create_platform_component(name="zed_platform", hw_design=XSA, os="standalone",
                                                cpu=CPU, domain_name=DOMAIN)
    platform.build()
    xpfm = glob.glob(os.path.join(WS, "zed_platform", "export", "**", "*.xpfm"), recursive=True)
    if not xpfm:
        sys.exit("The platform did not build. See the messages above.")
    app = client.create_app_component(name="pemu", platform=xpfm[0], domain=DOMAIN, template="empty_application")
    app.import_files(from_loc=os.path.join(ROOT, "host"), files=FILES, dest_dir_in_cmp="src")
    app.build()
finally:
    vitis.dispose()

elf = glob.glob(os.path.join(WS, "pemu", "build", "**", "pemu.elf"), recursive=True)
print("ELF: " + elf[0] if elf else "NO ELF: the program did not build. See the messages above.")
