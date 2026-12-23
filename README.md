
About

OpenWave JTAG test software by Istvan Nagy 2026
The GUI is under MIT license, the URJTAG is GPLv2.
The OpenWave GUI does not contain URJTAG sources, instead it calls the URJTAG command line EXE during run time from the "\urjtag" folder.
This was created (by AI vibe coding in Google AI Studio, Gemini 4 Hydrogen, plus a week of debugging) as an open source Live-System Boundary scan (JTAG) test software GUI for Windows, that runs on top of the open-source URJTAG (0.10 2009 binary) command line tools. 

This is a free open source Live-System Boundary scan (JTAG) test software GUI for Windows, that runs on top of the open-source URJTAG command line tools. This is an alternative to the following commercial tools: TopJtag Probe, UniversalScan, XJtag XJAnalyzer. This works with older-model Altera (even cheap knock-offs), Xilinx and Olymex USB/JTAG dongles, to display all pin states of JTAG connected chips on-board into a logic analyzer timing diagram display. Running OpenWave requires Olymex, Altera (Quartus Lite) or Xilinx (ISE, Vivado) software tools with their drivers installed first. We can connect to any JTAG-capable chips using our JTAG dongles, by making wire mapping adapters. Altera dongles have no TRST#, so the device TRST# pin needs to be pulled up by the adapter. The tool will need custom BSDL files for our chips. 
What this is: Live system boundary scan, for a logic analyzer timing diagram display. On a typical server or router motherboard design, all (20-80) voltage regulators are sequenced, dozens of device reset signals, thermal alerts, backplane status, device status and others. As a motherboard boots up, hundreds of slow system signals assert (transition once in a run time) in specific relative timing relationships. That is our init sequence, carefully designed. Or they supposed to, but on a prototype motherboard they may not. With this OpenWave tool we can observe/probe hundreds of signals at once, without holding or soldering probes to the prototype motherboard. This is doable if we designed our board with all those important system signals connecting to one or two small FPGA chips (that have the JTAG port, so the OpenWave GUI can talk to them). It has about 20Hz sample rate, so it is not meant for SPI or memory bus decoding, rather system initialization sequence debugging. But we can still observe whether there is activity or silence on those buses, which also helps during prototype debugging. 



OpenWave GitHub home:
https://github.com/buenoshun/OpenWave
The OW binary is supplied with all drivers and URJTAG binaries.

URJTAG official page:
https://urjtag.sourceforge.io/
Unofficial GitHub mirrors:
https://github.com/stappersg/urjtag
https://github.com/shuckc/urjtag

Xilinx dongle driver:
https://sourceforge.net/projects/libusb-win32/files/libusb-win32-releases/1.2.7.3/

Altera/FTDI dongle driver 
https://ftdichip.com/drivers/d2xx-drivers/

Xilinx Vivado:
Full or Lab edition.
https://www.amd.com/en/products/software/adaptive-socs-and-fpgas/vivado.html

Altera Quartus Lite:
https://www.altera.com/downloads/fpga-development-tools/quartus-prime-lite-edition-design-software-version-20-1-1-windows



------------------------------------------------------------------------------------------

Installation (binary)
1. Install Xilinx/Altera/Olimex complete software including Jtag drivers through the vendor 
   installers. Either the full IDE or a "Lab Edition" that is smaller. If we are using a 
   Xilinx dongle, then we need to run Vivado just before the OW installer, to load a dongle 
   firmware.    Vivado>Flow>OpenHWM>OpenTarget>AutoConnect   
   once it detected the cable, close Vivado. Do not restart.
2. Copy or unzip this folder to a short path, like C:\mytools\  or E:\temp\
3. Install open source USB dongle drivers and URJTAG binaries.
   Start the installer by right click on the installdrivers-runasadministrator.bat
   and select run as administrator. A command window will install Altera/FTDI, then a windows 
   GUI will install Xilinx USB driver together with the URJTAG binary. If we don’t have a Xilinx 
   dongle (or the same libUSB was already installed) press cancel, otherwise continue: select 
   install a device filter, then select "vid:03fd pid:0008...Xilinx...", (never PID:000F, 0F 
   means the Vivado detect was not run or didn't work) then press install, once done X-close. 
   Some of these drivers may or may not require turning off memory and driver blacklist in
   Windows-11 settings > Core Isolation.
4. Installation for the OpenWave GUI is not required. Just take a shortcut of the exe file to 
   the Windows desktop or Start menu.
5. Now restart the computer.

------------------------------------------------------------------------------------------

JTAG dongles:

We will use Altera or Xilinx JTAG dongles to access our chips from any chip vendor. For example
Access the pins of our Microchip Igloo2 FPGA using an Altera USB blaster dongle/cable.
We need to install both the vendor IDE with drivers, and the open source drivers for their dongles.
It is easier and cheaper to use the Altera knock off dongles. The Xilinx dongle must be initialized
by the Xilinx Vivado every time before we use it in OpenWave, while the Altera dongle doesn't need it.
Note that all of these dongles have 3.3V VIO, and most motherboard glue logic FPGAs/CPLDs are also
3.3V. but if we use a chip that is different (1.8V or 1.1V) then we might need some kind of a level 
translator adapter. Altera adapters pick up board IO voltage from the VCC pin between 1.5V...3.3V, with their internal level translator circuits.

Altera 
"USB-blaster" (knock-off Chinese USB Blaster, Original Altera USB Blaster, or TerAsic Blaster)
 1. Just make sure the Quartus Lite is installed.
 2. In OpenWave select Cable=usbblaster(native)
 3. If we connect to a chip other than Altera, then the cable adapter has to tie the chip's
   TRST pin to board VCC, since the altera dongle does not drive a TRST signal.

Xilinx 
"Platform Cable USB"
 1. Make sure Vivado is installed.
 2. Before  opening OpenWave, load the Xilinx Vivado Hardware Manager (Vivado>Flow>Open HWM) and detect 
    (OpenTarget, Auto Connect) the cable and chip. This is to initialize the dongle properly. 
    Close Xilinx ISE/Vivado.
 3. Start OpenWave, select Cable=xpc_ext(Xilinx)
    If it fails, close OW, then unplug USB cable, re-plug, load Vivado HWM again, close it, open OW.

Olimex Jlink 
  not tested

------------------------------------------------------------------------------------------

Step by step usage:
1. Open the exe/GUI
2. Connect cable to target, power the board up.
3. Put out board/chip BSDL files into the /bsdl sub folder.
   For FPGAs we need to use a post config BSDL file containing pin names. 
   Xilinx, Microchip, Lattice generate this from their FPGA compiler GUI.
   If we only have a generic BSDL file from the tool (like with Altera) or from the vendor website,
   then we can generate a post-config BSDL using the BSDLtool button in OW. It will need a PIN file
   generated from the vendor development tool about our FPGA code project.
4. In case of Xilinx, load up Vivado and detect chain (Vivado>Flow>OpenHWM>OpenTarget>AutoConnect)
   to allow the dongle to be loaded with proper firmware, then close Vivado. (open>detect>close)
   Altera and Olimex dongles don’t require this step.
5. Select Jtag cable used, in the "Cable:" drop-down menu. See steps above.
6. Press "Detect Chain". If the chain is working, then it will display a line at the top,
   showing what dongle was detected, and what chips were detected. For each chip we have a button
   to assign BSDL file. Now all the pins of all devices will appear on the left. 
   Each pin will be displayed with a string, containing device number, pin number, pin name,
   and cell direction. Each physical pin has a _i and an _o cell. We need to know which is valid
   for a particular signal, for example a RESET input will display a valid waveform on the *_i
   but an invalid one (stuck low or high) on the *_o. 
7. We can filter which pins we want to see, in the "Net Filter" box. We can filter for example
   only the "*_PGOOD_i" signals. Multiple wild char strings can be used if separated with " OR ".
8. Press "Play" to start capturing signal waveforms, then when done press "Pause".
   We can use control+scroll to zoom horizontally, regular scroll to go through the signal list.
   to find the ones that changed during capture, we can enable the checkbox "Toggling Pins Only".
   To capture system initialization sequences, we can power down the board (after initial chain
   setup, then press Play, then power on the board, then the capture should start without errors.


------------------------------------------------------------------------------------------
