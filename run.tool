#!/bin/zsh
# iOS 17 (iPadOS 17.7 21H16 userland) on iPhone 7 / 7 Plus (A10, T8010): d10ap, d101ap, d11ap, d111ap.
#
# Structure: the iPhone 7 iOS 16 script ("iPhone 7:7P iOS 16.6.1/run.tool": one restore, per-ECID boot files,
# 15 model files, Nicole's thermal plists, staged_system_apps mover, pongo stage), with the robustness fixes from
# the iPad Pro 2 iPadOS 18 script (~/Documents/iPad Pro 2 iPadOS 18/run/run.tool: step-waited irecovery, zip
# members over HTTP ranges instead of whole IPSWs, new-volume detection, overlay applied after apfs_invert,
# iOS 15 kernelcache deleted as in the 16 port). See README.md §7 and kc17/PORT_LOG.md.
#
# What boots:
#   kernel    artifacts/kernelcache.im4p = kc_run21f_prox (iPad 7 17.7 kc + iPhone 7 kexts, both modems: ICE + Mav;
#             run 21 + the 4 AppleProxDriver vt-slot fixes, proximity works in calls, 2026-12-10),
#             LZSS im4p. Older kernelcaches from the first-boot work are not shipped.
#   userland  iPad 7 (J171, Wi-Fi) 17.7 root + SystemOS/AppOS cryptexes, placed in preboot cryptex1/current
#             (the iPhone has no 16+ cryptex of its own to keep, so no currend/dyld patch is needed)
#   identity  the iPhone 7's own 15.8.8 device tree with the model renamed to J171AP (as the 16 port renamed it to
#             D20AP for the iPhone 8 userland). Per-model files the userland looks up by J171/J172 are pointed at
#             the iPhone 7's 15 files. product-type stays iPhone9,x. The real iPhone identity is README §7 item 3.
#   sepOS     the iPad Pro 2 (T8011) sepOS patched for T8010, as in the 16 port ("iPhone 7:7P iOS 16.6.1/SEP
#             code.txt"), built by tools/build_custom_sep.sh into deps/custom_sep.im4p. This is required:
#             the iPad 7 sepOS boots but the home button and Touch ID don't work (the iPhone 7 has the iPad Pro 2's
#             2nd-gen sensor protocol, not the iPad 7's 1st-gen one). It is the DEFAULT since 2026-12-08 (boots, home
#             button confirmed). Earlier builds failed at "SEP/OS failed to boot at stage 1" only because they were
#             encrypted with a wrong key. SEP=stock selects the stock iPad 7 sepOS (sep-firmware.j171).
#
#   cellular  bbspoof (artifacts/bbspoof.dylib) loaded into CommCenter only. Intel (D101/D111): radio identity of the
#             iPhone 8 sibling (D201/D211), FDR links ICE17->ICE16; 3G calls/SMS/data work. For LTE the ICE16 needs the
#             carrier's iPhone 7 PRI and the global GRI that 15.8.8 pushes (the SE 2 bundles have none): run.tool stages
#             them from the 15.8.8 root (tools/bbspoof/ice_carrier_files.py -> usr/share/bbspoof, GRI into Default.bundle)
#             and bbspoof's PRI/GRI/link-path hooks hand them to CommCenter, signed v2/RSA (ported from the 18 port,
#             2026-12-11; 4G confirmed on 17 the same day). Qualcomm (D10/D11):
#             radio identity J208AP (iPad Pro 10.5 Cellular, the same Mav16 modem, native in 17.7), phone caps from the
#             iPhone 12; calls/SMS/4G data verified on a 7 Plus. iPhone carrier bundles from the SE 2.
#
#   motion    locationd loads locspoof (artifacts/locspoof.dylib, tools/locspoof): model spoof for locationd (SE 2 on
#             Intel; Qualcomm iPhone 8 D20 on D10/D11, which also gives modem GPS),
#             iOS 15 AOP firmware compatibility (command size probe, device-motion 88->100, CompassCalibration
#             77->89). The iOS 15 Compass app (data volume) loads dmfix (artifacts/dmfix.dylib, tools/dmfix).
#
# Not done yet (marked TODO below): 17-only device tree properties (needs the 15 vs 17 tree diff), Wi-Fi
# PlatformConfig for the iPhone 7 module (17's dext only has the iPad 7 "rudder" configs).
#
# The iPhone must be on iOS 15.8.8 (19H422), set up and activated, with no passcode and no Touch ID.
#
# Install also puts Wi-Fi SSH on the new system volume (dropbear on port 2222, key artifacts/portssh_key) and the
# iPhone boot logos. Earlier first-boot debug modes (DIAG, UMD_*, MKMIG, MIG_OFF, BBD_OFF, ...) were removed
# 2026-12-08; the old script is not shipped.
#
# Data volume: 17 runs "Enhanced APFS" (DT /filesystems e-apfs, always shipped), which wants the 15 Data volume split
# into Data + "User", as Apple's Upgrade Install ramdisk does before the first 17 boot. The install checks the volume
# names (apfs.util -p from the SSH ramdisk). If there's no "User" volume, or the names can't be read, it writes
# boot_<ecid>/needs_rd17 and offers to run the split (RD17) right away. A normal boot refuses while that marker is there
# (it offers RD17 instead). The marker goes once the user confirms the split ramdisk's summary. This iPhone 7 was split
# on 2026-12-07 (RD17 run 20), so update installs over it skip all of this. Untested: the split on a phone that never
# booted 17 (here it came after some unsplit e-apfs boots), and apfs.util in the 15.8.8 SSH ramdisk.
#
# Env: SEP=stock                   use the stock iPad 7 17.7 sepOS (no home button / Touch ID). Default: deps/custom_sep.im4p (built from the IPSWs)
#                                  (patched iPad Pro 2; SEP=custom is accepted and means the same)
#      SEP_FILE=<path>             send this sepOS im4p (wins over SEP)
#      BOOT_ARGS='...'             replace the boot-args (default: -v wdt=-1 wlan.factory=1, as the 16 port)
#  Quick updates of an installed system (SSH ramdisk, change one thing, reboot; Data untouched):
#      CELL_ONLY=1                 (re)install the cellular setup (bbspoof, CommCenter swap, carrier bundles, loctable,
#                                  baseband/FDR links). Safe to repeat.
#      DT_ONLY=1                   rebuild and overwrite just the device tree (devicetred.img4) in preboot
#      FW_ONLY=1                   re-wrap and overwrite just the FUD coprocessor firmwares (AOP, EVA) in preboot
#      KC_ONLY=1                   overwrite just the kernelcache (kernelcachd) in preboot
#      KC_FILE=<path>              kernelcache im4p to ship (install or KC_ONLY; default artifacts/kernelcache.im4p)
#      SSH_INSTALL=1               (re)install the Wi-Fi SSH on the system volume; =remove takes it off
#      RD17=1                      one time per phone, after the install and before the first normal 17 boot: boot
#                                  deps/rd17.dmg (Apple's 17.7 Upgrade ramdisk + tools/rd17 payload, REAL SPLIT build
#                                  v21), which backs up the activation files and splits Data into Data + User with
#                                  apfs_migrator. It does nothing if a User volume already exists.
#  Recovery helpers:
#      AUTOBOOT_FIX=1              device in Recovery mode: setenv auto-boot true + saveenv, reboot (also done automatically
#                                  whenever the script waits for DFU and finds a Recovery-mode device)
#      NVRAM_RESET=1               clear the device nvram (stale boot state), restore p1-fakefs-rootdev, reboot. Safe.
#                                  =fix: only remove keybagd's note and set auto-boot=true

set -eo pipefail

[[ -n "$KC_FILE" ]] && KC_FILE="${KC_FILE:A}"
[[ -n "$SEP_FILE" ]] && SEP_FILE="${SEP_FILE:A}"
cd "${0:A:h}"
P="$PWD"

artifacts_path="$P/artifacts"          # shipped with the script
deps_path="$P/deps"                    # downloads cached between runs
boot_base="$P/boot"                    # persistent per-ECID boot files

ipsw_17='https://updates.cdn-apple.com/2024FallFCS/fullrestores/062-78914/A081E8C4-D00A-4FC5-A650-A42EA1726236/iPad_10.2_17.7_21H16_Restore.ipsw'
ipsw_15_7='https://updates.cdn-apple.com/2025FallFCS/fullrestores/122-77496/774C7319-F63C-4C05-9C6C-49F5F0966540/iPhone_4.7_P3_15.8.8_19H422_Restore.ipsw'
ipsw_15_7p='https://updates.cdn-apple.com/2025FallFCS/fullrestores/122-77525/29E86E57-1478-4ABD-BF2F-3CA41EF1CB7E/iPhone_5.5_P3_15.8.8_19H422_Restore.ipsw'
ipsw_se2='https://updates.cdn-apple.com/2024FallFCS/fullrestores/062-78884/388F9385-8AF0-43A5-9E5E-D5DB4D171296/iPhone12,8_17.7_21H16_Restore.ipsw'
se2_root=044-18440-018.dmg             # its root image (BuildManifest d79ap OS)
ipsw_ipp2='https://updates.cdn-apple.com/2024FallFCS/fullrestores/062-79162/2BF98484-9B71-4DCA-9957-68C168DBF85D/iPad_Pro_HFR_17.7_21H16_Restore.ipsw'
required_build=19H422
spoof=j171ap                           # 17.7 BuildManifest identity and device-tree model
spoof_up=J171

boot_args='-v wdt=-1 wlan.factory=1'
p1_flags=0x4000001
[[ -n "$BOOT_ARGS" ]] && boot_args="$BOOT_ARGS"

rm -rf "$P/temp"
mkdir -p "$P/temp"
pushd "$P/temp" > /dev/null

setopt local_traps
trap 'killall iproxy 2> /dev/null' EXIT

# MARK: utilities

function user_message
{
	echo "\e[35m$1\e[0m" >&2
}

function user_prompt_enter
{
	echo -n "\e[35m($1) \e[0m"
	read
}

function user_prompt_yes_no
{
	echo -n "\e[35m($1 y/n) \e[0m"
	read answer
	[[ "$answer" == y || "$answer" == Y ]]
}

function user_countdown
{
	for count in {$1..1}
	do
		user_message "$count..."
		sleep 1
	done
}

# a device sitting in Recovery mode (auto-boot=false after a keybagd/panic reboot, or a failed boot): set auto-boot=true
# from iBoot so the next boot doesn't fall back into recovery. Touches nothing else in nvram.
function recovery_autoboot_fix
{
	[[ "$(irecovery -q 2> /dev/null)" == *'MODE: Recovery'* ]] || return 1
	user_message 'device is in Recovery mode: setting auto-boot=true (setenv + saveenv)'
	irec -c 'setenv auto-boot true' || return 1
	irec -c 'saveenv' || return 1
	user_message 'auto-boot=true saved'
	return 0
}

function user_dfu_helper
{
	recovery_autoboot_fix || true
	while [[ "$(irecovery -q 2> /dev/null)" != *'MODE: DFU'* ]]
	do
		user_prompt_enter 'no dfu device found, enter for instructions'

		user_message 'get ready'
		user_countdown 3

		user_message 'hold \e[4mvolume down\e[24m + \e[4mpower\e[24m'
		user_countdown 10

		user_message 'release \e[4mpower\e[24m, keep holding \e[4mvolume down\e[24m'
		user_countdown 10
	done
}

function get_dfu_ecid
{
	irecovery -q | grep '^ECID:' | cut -d x -f 2 | sed 's/^0*//;y/abcdef/ABCDEF/'
}

# model from the DFU device: sets $model, $size (7 / 7p), $model_dir (the 15 per-model folder name)
function check_model
{
	model="$(irecovery -q | grep '^MODEL:' | awk '{print $2}')"
	case "$model" in
		d10ap)  size=7;  model_dir=D10;  modem=mav; model_string='iPhone 7 (Qualcomm modem)' ;;
		d101ap) size=7;  model_dir=D101; modem=ice; model_string='iPhone 7 (Intel modem)' ;;
		d11ap)  size=7p; model_dir=D11;  modem=mav; model_string='iPhone 7 Plus (Qualcomm modem)' ;;
		d111ap) size=7p; model_dir=D111; modem=ice; model_string='iPhone 7 Plus (Intel modem)' ;;
		*) user_message "this script supports the iPhone 7 / 7 Plus (d10/d101/d11/d111) only; found '$model'"; exit 1 ;;
	esac
	llb_family="${model:0:3}"            # d10 / d11 (one LLB per size)
}

# wait until a DFU/Recovery device answers irecovery (USB re-enumerates slowly on newer macOS)
function wait_irecovery
{
	local i
	for i in {1..60}
	do
		irecovery -q > /dev/null 2>&1 && return 0
		sleep 0.25
	done
	return 1
}

# irecovery send/command, retried while the device re-enumerates
function irec
{
	local i
	for i in {1..8}
	do
		wait_irecovery || true
		irecovery "$@" > /dev/null 2>&1 && return 0
		sleep 0.5
	done
	user_message "irecovery $* failed"
	return 1
}

# sshrd.sh's boot sequence for CPID 0x8010 (iBSS, iBEC, go, then the ramdisk files), with each step waiting for
# the device instead of fixed sleeps
function boot_sshrd_images
{
	local R="$PWD/sshramdisk"
	user_message 'pwning and booting the SSH ramdisk'
	gaster pwn > /dev/null
	gaster reset > /dev/null 2>&1 || true

	irec -f "$R/iBSS.img4"
	sleep 2
	irec -f "$R/iBEC.img4"
	irec -c go
	sleep 3

	irec -f "$R/logo.img4"
	irec -c 'setpicture 0x1'
	irec -f "$R/ramdisk.img4"
	irec -c ramdisk
	irec -f "$R/devicetree.img4"
	irec -c devicetree
	irec -f "$R/trustcache.img4"
	irec -c firmware
	irec -f "$R/kernelcache.img4"
	irec -c bootx
}

function boot_ssh_ramdisk
{
	pushd SSHRD_Script > /dev/null
	# 15.8.8 is Darwin 21: sshrd.sh's ramdisk build has no `-copyuid root` step there, so no password prompt
	./sshrd.sh 15.8.8
	boot_sshrd_images
	popd > /dev/null

	sleep 15

	killall iproxy 2> /dev/null || true
	iproxy 2222 22 > /dev/null &

	sleep 5
}

function ios_ssh
{
	for retry in {1..5}
	do
		sshpass -p alpine ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -p 2222 root@localhost "$@" && return

		user_message "ssh command failed ($*), retrying"
		sleep 5
	done

	user_message 'giving up'
	exit 1
}

function ios_ssh_try
{
	sshpass -p alpine ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -p 2222 root@localhost "$@"
}

function ios_scp_to
{
	local extra_args=()
	[[ "$(scp 2>&1)" == *O* ]] && extra_args=(-O)

	for retry in {1..5}
	do
		sshpass -p alpine scp -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -P 2222 $extra_args "$1" "root@localhost:$2" && return

		user_message "scp command failed ($1 -> $2), retrying"
		sleep 5
	done

	user_message 'giving up'
	exit 1
}

# one member of a remote zip (IPSW) over HTTP ranges, with SSHRD_Script's pzb: <url> <member path> <out file>
function zip_get
{
	local d="${deps_path:?}/.zip_get"
	user_message "fetching ${2:t}"
	rm -rf "${d:?}"; mkdir -p "$d"
	( cd "$d" && "$deps_path/SSHRD_Script/Darwin/pzb" -g "$2" "$1" ) || true
	[[ -s "$d/${2:t}" ]] || { user_message "failed to fetch $2"; exit 1 }
	mv "$d/${2:t}" "$3"
	rm -rf "${d:?}"
}

# path of a component in the 17.7 IPSW for a $spoof identity: manifest_path <key> [Erase|Update] (e.g. Cryptex1,SystemOS)
function manifest_path
{
	local bm="$deps_path/BuildManifest17.plist" i=0 dc rb behavior="${2:-Erase}"
	while dc="$(PlistBuddy -c "Print :BuildIdentities:$i:Info:DeviceClass" "$bm" 2> /dev/null)"
	do
		rb="$(PlistBuddy -c "Print :BuildIdentities:$i:Info:RestoreBehavior" "$bm" 2> /dev/null || true)"
		if [[ "$dc" == "$spoof" && "$rb" == "$behavior" ]]
		then
			PlistBuddy -c "Print :BuildIdentities:$i:Manifest:$1:Info:Path" "$bm"
			return
		fi
		i=$(( i + 1 ))           # (not (( i++ )): status 1 at 0 trips set -e)
	done
	user_message "no $1 for $spoof ($behavior) in the 17.7 BuildManifest"
	exit 1
}

# MARK: dependencies

function check_and_get_deps
{
	if [[ $(arch) == arm64 ]] && ! arch -x86_64 true 2> /dev/null
	then
		user_message 'please install rosetta and re-run the script'
		open -b com.apple.OAHSoftwareUpdateApp
		exit 1
	fi

	for tool in curl unzip hdiutil df /usr/libexec/PlistBuddy
	do
		command -v $tool > /dev/null || { user_message "missing $tool"; exit 1 }
	done

	for f in "$artifacts_path/kernelcache.im4p" \
	         "$artifacts_path/thermal monitor/D20AP-Info.plist" \
	         "$artifacts_path/thermal monitor/D21AP-Info.plist" \
	         "$artifacts_path/tools/openra1n" \
	         "$artifacts_path/tools/iBootpatch2" \
	         "$artifacts_path/tools/pongoterm" \
	         "$artifacts_path/tools/devicetree-parse" \
	         "$artifacts_path/tools/devicetree-repack"
	do
		[[ -e "$f" ]] || { user_message "missing input: $f"; exit 1 }
	done
	# Wi-Fi SSH key for the installed phone: made here once, private half stays on this Mac (.gitignore)
	if [[ ! -s "$artifacts_path/portssh_key.pub" ]]
	then
		user_message 'making the SSH key for the phone (artifacts/portssh_key)'
		ssh-keygen -q -t ed25519 -N '' -C iphone-port -f "$artifacts_path/portssh_key" || { user_message 'ssh-keygen failed'; exit 1 }
	fi
	xattr -cr "$artifacts_path/tools"
	chmod +x "$artifacts_path/tools/"*

	# our tools first, so the user's own irecovery/gaster/img4/palera1n are never picked
	path=("$artifacts_path/tools" "$deps_path/SSHRD_Script/Darwin" "$deps_path" /usr/libexec $path)

	if [[ ! -e "$deps_path/.complete" ]]
	then
		user_prompt_enter 'missing shared dependencies, enter to fetch them'

		# keep what has its own completion check
		find "$deps_path" -mindepth 1 -maxdepth 1 ! -name 15files ! -name 17images ! -name se2 -exec rm -rf {} + 2> /dev/null || true
		mkdir -p "$deps_path"
		pushd "$deps_path" > /dev/null

		user_message 'fetching shared dependencies'

		curl -Lf 'https://github.com/verygenericname/SSHRD_Script/archive/d99ec4a19172b87d80fd9dea25eabf39291425a0.zip' | tar xf -
		mv SSHRD_Script-* SSHRD_Script
		curl -Lf 'https://github.com/verygenericname/sshtars/archive/9f9551a14a268148d920370635e9c1bce33bf49c.zip' | tar xf -
		mv sshtars-*/* SSHRD_Script/sshtars
		rmdir sshtars-*
		chmod +x SSHRD_Script/Darwin/*
		# gaster (checkm8 pwn for the SSH ramdisk): built from source at a pinned commit. Its only prebuilt is a nightly.link
		# CI artifact (also what sshrd.sh falls back to), which stopped resolving (404/500 on 2026-12-08). Needs Xcode CLT.
		xcrun -sdk macosx -f clang > /dev/null 2>&1 || { user_message 'gaster needs the Xcode command line tools: xcode-select --install'; exit 1 }
		curl -Lf -o gaster-src.zip 'https://github.com/verygenericname/gaster/archive/d4b98423ee92935ba04646ea41a1ed74a27202a1.zip'
		unzip -o -q gaster-src.zip
		make -C gaster-d4b98423ee92935ba04646ea41a1ed74a27202a1 macos > gaster-build.log 2>&1 || { user_message "gaster build failed (see $deps_path/gaster-build.log)"; exit 1 }
		mv gaster-d4b98423ee92935ba04646ea41a1ed74a27202a1/gaster SSHRD_Script/Darwin/gaster
		rm -rf gaster-src.zip gaster-d4b98423ee92935ba04646ea41a1ed74a27202a1 gaster-build.log
		chmod +x SSHRD_Script/Darwin/gaster

		curl -LfO 'https://github.com/asdfugil/ipad6-ipados18/releases/download/2025.11.17/Pongo.bin'
		curl -LfO 'https://github.com/asdfugil/ipad6-ipados18/releases/download/2025.11.17/ramdisk.dmg'
		curl -LfO 'https://github.com/asdfugil/ipad6-ipados18/releases/download/2025.11.17/checkra1n-kpf-pongo'
		curl -LfO 'https://github.com/asdfugil/ipad6-ipados18/releases/download/2025.11.17/binpack.dmg'
		curl -LfO 'https://sep.lol/files/releases/v1.0.4/046aaa68a518c270f3050363c4ce6e0eab0129797a8a0b711f1e9f526266970c47eb4b482298d620e9b8d6546f764fd3/sep_racer'
		curl -LfO 'https://github.com/palera1n/palera1n/releases/download/v2.4/palera1n-macos-universal'
		chmod +x palera1n-macos-universal

		touch .complete
		popd > /dev/null
	fi

	chmod +x "$deps_path/SSHRD_Script/Darwin/"*

	# small firmware files over HTTP ranges, each fetched once (incremental)
	[[ -s "$deps_path/BuildManifest17.plist" ]] || zip_get "$ipsw_17" BuildManifest.plist "$deps_path/BuildManifest17.plist"
	[[ -s "$deps_path/sep-firmware.$spoof.im4p" ]] || zip_get "$ipsw_17" "$(manifest_path SEP)" "$deps_path/sep-firmware.$spoof.im4p"
	# custom sepOS (default): the iPad Pro 2 j121 one patched for T8010 and re-wrapped in the iPad 7 j171 im4p
	if [[ -z "$SEP_FILE" && "$SEP" != stock && ! -s "$deps_path/custom_sep.im4p" ]]
	then
		[[ -s "$deps_path/sep-firmware.j121.im4p" ]] || zip_get "$ipsw_ipp2" Firmware/all_flash/sep-firmware.j121.RELEASE.im4p "$deps_path/sep-firmware.j121.im4p"
		user_message 'building the custom sepOS'
		zsh "$P/tools/build_custom_sep.sh" > /dev/null || { user_message 'custom sepOS build failed (tools/build_custom_sep.sh); SEP=stock for the iPad 7 sepOS'; exit 1 }
	fi
	[[ -s "$deps_path/DeviceTree.$spoof.im4p" ]] || zip_get "$ipsw_17" "$(manifest_path DeviceTree)" "$deps_path/DeviceTree.$spoof.im4p"   # 17 DT property donor
	[[ -s "$deps_path/AVE.im4p" ]] || zip_get "$ipsw_17" Firmware/ave/AppleAVE2FW_H9.im4p "$deps_path/AVE.im4p"
	# AOP firmware: iPhone 7 15.8.8 (t8010aop), not iPad 7 17 (ipad7caop). The 17 kernel doesn't look up AOP by name
	# (no firmware-name string in kc), so the file-path (FUD/AOP.img4) is what matters. Keep iPhone hardware match.
	[[ -s "$deps_path/AOP.im4p" ]] || zip_get "$ipsw_15_7" "Firmware/AOP/aopfw-t8010aop.im4p" "$deps_path/AOP.im4p"
	local m
	for m in d10ap d101ap
	do
		[[ -s "$deps_path/DeviceTree.$m.im4p" ]] || zip_get "$ipsw_15_7" "Firmware/all_flash/DeviceTree.$m.im4p" "$deps_path/DeviceTree.$m.im4p"
	done
	for m in d11ap d111ap
	do
		[[ -s "$deps_path/DeviceTree.$m.im4p" ]] || zip_get "$ipsw_15_7p" "Firmware/all_flash/DeviceTree.$m.im4p" "$deps_path/DeviceTree.$m.im4p"
	done
	[[ -s "$deps_path/LLB.d10.im4p" ]] || zip_get "$ipsw_15_7"  Firmware/all_flash/LLB.d10.RELEASE.im4p "$deps_path/LLB.d10.im4p"
	[[ -s "$deps_path/LLB.d11.im4p" ]] || zip_get "$ipsw_15_7p" Firmware/all_flash/LLB.d11.RELEASE.im4p "$deps_path/LLB.d11.im4p"

	cp -R "$deps_path/SSHRD_Script" .
	chmod -R +x SSHRD_Script
	cp "$deps_path/Pongo.bin" "$deps_path/sep_racer" "$deps_path/checkra1n-kpf-pongo" "$deps_path/ramdisk.dmg" "$deps_path/binpack.dmg" .

	path=("$artifacts_path/tools" "$PWD/SSHRD_Script/Darwin" "$deps_path" ${path:#$deps_path/SSHRD_Script/Darwin})

	for tool in img4 iBoot64Patcher irecovery gaster iproxy sshpass pzb
	do
		[[ "$(command -v $tool)" == "$PWD/SSHRD_Script/Darwin/$tool" ]] || { user_message "missing $tool in SSHRD_Script"; exit 1 }
	done
}

# install-only inputs (booting an installed iPhone needs none of these). Needs $size.
function check_install_deps
{
	local free_gb

	# iPadOS 17.7 root + SystemOS + AppOS cryptexes (+ their trust caches and root hashes) for $spoof
	local d17="$deps_path/17images"
	if [[ ! -e "$d17/.complete" ]]
	then
		free_gb=$(( $(df -k "$deps_path" | awk 'NR == 2 { print $4 }') / 1024 / 1024 ))
		(( free_gb >= 15 )) || { user_message "the iPadOS 17.7 images need about 15 GB free; only $free_gb GB free"; exit 1 }
		user_prompt_enter 'missing the iPadOS 17.7 images (about 9 GB), enter to fetch them'
		rm -rf "${d17:?}"
		mkdir -p "$d17"
		zip_get "$ipsw_17" "$(manifest_path OS)" "$d17/root.dmg"
		zip_get "$ipsw_17" "$(manifest_path Cryptex1,SystemOS)" "$d17/os.dmg"
		zip_get "$ipsw_17" "$(manifest_path Cryptex1,SystemTrustCache)" "$d17/os.dmg.trustcache"
		zip_get "$ipsw_17" "$(manifest_path Cryptex1,SystemVolume)" "$d17/os.dmg.root_hash"
		zip_get "$ipsw_17" "$(manifest_path Cryptex1,AppOS)" "$d17/app.dmg"
		zip_get "$ipsw_17" "$(manifest_path Cryptex1,AppTrustCache)" "$d17/app.dmg.trustcache"
		zip_get "$ipsw_17" "$(manifest_path Cryptex1,AppVolume)" "$d17/app.dmg.root_hash"
		touch "$d17/.complete"
	fi

	# iPhone 7 / 7 Plus files from the 15.8.8 root image (downloaded, mounted read-only, deleted after):
	# multitouch FW, Wi-Fi BCM4355 C0 FW, camera plists (AVCaptureSession, CameraSetup), VirtualAudio.plugin, audio tunings, thermal plists (all four
	# models of the size), Compass.app (patched for dmfix in build_overlay),
	# ProgressUI apple-logo*~iphone.png (the 7 Plus @3x boot logos)
	local d15="$deps_path/15files/$size"
	# .cb1: the carrier bundle files for the Intel modem (iPhone 7 PRIs, Default.bundle GRI and signatures; used by
	# build_cell_overlay via tools/bbspoof/ice_carrier_files.py). A cache with .complete3 but no .cb1 refetches the
	# root image for those alone.
	local cbpat='^System/Library/Carrier Bundles/iPhone/([^/]+\.bundle/(Info\.plist|overrides_D101_D111\.(der\.pri|plist)|signatures/overrides_D101_D111\.plist)|Default\.bundle/(global_setting_[A-Z]\.gri|signatures/common\.plist))$'
	if [[ -e "$d15/.complete3" && ! -e "$d15/.cb1" ]]
	then
		local url root15
		if [[ $size == 7 ]]; then url="$ipsw_15_7"; root15=098-68844-067.dmg; else url="$ipsw_15_7p"; root15=098-68728-067.dmg; fi
		free_gb=$(( $(df -k "$deps_path" | awk 'NR == 2 { print $4 }') / 1024 / 1024 ))
		(( free_gb >= 8 )) || { user_message "the iOS 15 root image needs about 8 GB free; only $free_gb GB free"; exit 1 }
		user_message 'fetching the iOS 15.8.8 root image again for its iPhone 7 carrier files (deleted after)'
		mkdir -p "$d15/mnt"
		zip_get "$url" "$root15" "$d15/root15.dmg"
		hdiutil attach -readonly -nobrowse -noautoopen -noverify -mountpoint "$d15/mnt" "$d15/root15.dmg" > /dev/null || { user_message 'failed to mount the iOS 15 root image'; exit 1 }
		trap "hdiutil detach '$d15/mnt' -quiet 2> /dev/null" EXIT
		( cd "$d15/mnt" && find . -type f | sed 's|^\./||' | LC_ALL=C grep -E "$cbpat" ) > "$d15/list.txt" || true
		(( $(wc -l < "$d15/list.txt") > 200 )) || { user_message "only $(wc -l < "$d15/list.txt") carrier files matched in the iOS 15 root image"; exit 1 }
		tar --no-mac-metadata -cf - -C "$d15/mnt" -T "$d15/list.txt" | tar -xf - -C "$d15/files"
		hdiutil detach "$d15/mnt" -quiet
		trap - EXIT
		rmdir "$d15/mnt"
		rm "$d15/root15.dmg" "$d15/list.txt"
		touch "$d15/.cb1"
	fi
	# .complete3: caches from before Compass.app, the thermal plists and the ProgressUI logos were added get refetched
	if [[ ! -e "$d15/.complete3" ]]
	then
		local url root15
		if [[ $size == 7 ]]
		then
			url="$ipsw_15_7"; root15=098-68844-067.dmg
		else
			url="$ipsw_15_7p"; root15=098-68728-067.dmg
		fi
		free_gb=$(( $(df -k "$deps_path" | awk 'NR == 2 { print $4 }') / 1024 / 1024 ))
		(( free_gb >= 8 )) || { user_message "the iOS 15 root image needs about 8 GB free; only $free_gb GB free"; exit 1 }
		user_message 'fetching the iOS 15.8.8 root image (deleted once the needed files are copied)'
		rm -rf "${d15:?}"
		mkdir -p "$d15/files" "$d15/mnt"
		zip_get "$url" "$root15" "$d15/root15.dmg"
		hdiutil attach -readonly -nobrowse -noautoopen -noverify -mountpoint "$d15/mnt" "$d15/root15.dmg" > /dev/null || { user_message 'failed to mount the iOS 15 root image'; exit 1 }
		trap "hdiutil detach '$d15/mnt' -quiet 2> /dev/null" EXIT
		local pat='^(usr/share/firmware/multitouch/.*|usr/share/firmware/wifi/C-4355__s-C0/.*|System/Library/PrivateFrameworks/CMCapture\.framework/D1[01]1?/(AVCaptureSession|CameraSetup)\.plist|Library/Audio/Plug-Ins/HAL/VirtualAudio\.plugin/.*|Library/Audio/Tunings/D1[01]1?/.*|System/Library/ThermalMonitor/D1[01]1?AP-Info\.plist|(private/var/staged_system_apps|Applications)/Compass\.app/.*|System/Library/PrivateFrameworks/ProgressUI\.framework/apple-logo[^/]*~iphone\.png)$'
		( cd "$d15/mnt" && find . \( -type f -o -type l \) | sed 's|^\./||' | LC_ALL=C grep -E "$pat" ) > "$d15/list.txt" || true
		(( $(wc -l < "$d15/list.txt") > 20 )) || { user_message "only $(wc -l < "$d15/list.txt") files matched in the iOS 15 root image"; exit 1 }
		( cd "$d15/mnt" && find . -type f | sed 's|^\./||' | LC_ALL=C grep -E "$cbpat" ) >> "$d15/list.txt" || true
		tar --no-mac-metadata -cf - -C "$d15/mnt" -T "$d15/list.txt" | tar -xf - -C "$d15/files"
		hdiutil detach "$d15/mnt" -quiet
		trap - EXIT
		rmdir "$d15/mnt"
		rm "$d15/root15.dmg" "$d15/list.txt"
		touch "$d15/.complete3" "$d15/.cb1"
	fi

	get_se2_files
	get_rd17
}

# get_rd17: deps/rd17.dmg, the Data split ramdisk (run_rd17), built by tools/rd17/build_rd17.sh from Apple's iPad 7 17.7
# Update ramdisk with the shipped payload (tools/rd17/rd17payload, REAL_SPLIT v21). Its HFS+ writer is Legacy-iOS-Kit's
# hfsplus (libdmg-hfsplus), pinned to the commit that was tested.
function get_rd17
{
	[[ "$deps_path/rd17.dmg" -nt "$P/tools/rd17/rd17payload" ]] && return   # rebuilt when the payload changes
	local hfs="$deps_path/bin/hfsplus"
	if [[ ! -x "$hfs" ]]
	then
		mkdir -p "${hfs:h}"
		curl -Lfs -o "$hfs.part" 'https://raw.githubusercontent.com/LukeZGD/Legacy-iOS-Kit/145fe0b9be1a3de979d3cc396fca478ea58b8e67/bin/macos/hfsplus' \
			|| { user_message 'failed to fetch hfsplus (Legacy-iOS-Kit)'; exit 1 }
		[[ "$(shasum -a 256 "$hfs.part" | cut -d' ' -f1)" == c44bca3a442ed628ac39b416a7a02854b7d3005a68c654cd4844ff8933c13ee7 ]] \
			|| { rm -f "$hfs.part"; user_message 'hfsplus checksum mismatch'; exit 1 }
		chmod +x "$hfs.part"; xattr -c "$hfs.part"; mv "$hfs.part" "$hfs"
	fi
	[[ -s "$deps_path/ramdisk17_update.im4p" ]] || zip_get "$ipsw_17" "$(manifest_path RestoreRamDisk Update)" "$deps_path/ramdisk17_update.im4p"
	user_message 'building the Data split ramdisk (rd17.dmg)'
	zsh "$P/tools/rd17/build_rd17.sh" > rd17_build.log 2>&1 || { user_message "rd17 build failed (see $PWD/rd17_build.log)"; exit 1 }
	rm -f rd17_build.log
}

# se2_extract <mounted SE 2 17.7 root> <out dir>: the iPhone files the iPad 17.7 userland lacks, from the iPhone SE 2's
# root image (same 21H16 build). <out>/root gets the files in artifacts/se2_files.txt: ~iphone wallpaper data, the 460
# ~iphone resources, KBLayouts_iPhone.dat, the ProgressUI ~iphone boot logos and the
# whole Carrier Bundles/iPhone folder. <out>/apps gets Phone and Wallet translated arm64e -> arm64 (tools/e2a).
function se2_extract
{
	local mnt="$1" out="$2"
	mkdir -p "$out/root" "$out/apps/Applications"
	tar --no-mac-metadata -cf - -C "$mnt" -T "$artifacts_path/se2_files.txt" | tar -xf - -C "$out/root" \
		|| { user_message 'copying the SE 2 files failed'; exit 1 }
	[[ -s "$out/root/System/Library/PrivateFrameworks/TextInputUI.framework/KBLayouts_iPhone.dat" && -d "$out/root/System/Library/Carrier Bundles/iPhone/Default.bundle" ]] \
		|| { user_message 'SE 2 files incomplete'; exit 1 }
	local app
	for app in Applications/MobilePhone.app private/var/staged_system_apps/Passbook.app
	do
		zsh "$P/tools/e2a/e2a_app.sh" "$mnt/$app" "$out/apps/Applications" > /dev/null 2>&1 || { user_message "e2a of ${app:t} failed"; exit 1 }
	done
	# FairPlay daemon: the SE 2's own fairplayd.H2, translated arm64e -> arm64 (e2a: PAC ops, SWPAL, CASAL) and ad hoc
	# signed with its own entitlements; build_overlay installs it as fairplayd.A2 (see there).
	mkdir -p "$out/fairplay"
	codesign -d --entitlements - --xml "$mnt/usr/sbin/fairplayd.H2" > "$out/fairplay/ents.plist" 2> /dev/null
	python3 -I "$P/tools/e2a/e2a.py" "$mnt/usr/sbin/fairplayd.H2" "$out/fairplay/fairplayd.H2" > "$out/fairplay/e2a.log" 2>&1 \
		|| { user_message "e2a of fairplayd.H2 failed (see $out/fairplay/e2a.log)"; exit 1 }
	chmod 755 "$out/fairplay/fairplayd.H2"
	codesign -f -s - -i com.apple.fairplayd.H2 --entitlements "$out/fairplay/ents.plist" --generate-entitlement-der "$out/fairplay/fairplayd.H2" 2> /dev/null \
		|| { user_message 'codesign of fairplayd.H2 failed'; exit 1 }
	# Apple Watch companion stack (Bridge.app, its daemons and bundles, 38 SE 2 cache images): tools/watch/build_watch.sh
	user_message 'building the Watch app files from the SE 2 root'
	zsh "$P/tools/watch/build_watch.sh" "$mnt" "$out/watch" > "$out/watch_build.log" 2>&1 \
		|| { user_message "building the Watch files failed (see $out/watch_build.log)"; exit 1 }
}

# get_se2_files: deps/se2 from the iPhone SE 2 17.7 IPSW (root image downloaded, mounted read-only, deleted after)
function get_se2_files
{
	local d="$deps_path/se2" free_gb
	# deps/se2 from before the Watch step or the SE 2 fairplayd (2026-12-11): fetch again
	[[ -e "$d/.complete" && -e "$d/watch/.complete" && -s "$d/fairplay/fairplayd.H2" ]] && return
	free_gb=$(( $(df -k "$deps_path" | awk 'NR == 2 { print $4 }') / 1024 / 1024 ))
	(( free_gb >= 8 )) || { user_message "the iPhone SE 2 17.7 root image needs about 8 GB free; only $free_gb GB free"; exit 1 }
	user_message 'fetching the iPhone SE 2 17.7 root image, 5.7 GB (deleted once the needed files are copied)'
	rm -rf "${d:?}"
	mkdir -p "$d/mnt"
	zip_get "$ipsw_se2" "$se2_root" "$d/root.dmg"
	hdiutil attach -readonly -nobrowse -noautoopen -noverify -mountpoint "$d/mnt" "$d/root.dmg" > /dev/null || { user_message 'failed to mount the SE 2 root image'; exit 1 }
	trap "hdiutil detach '$d/mnt' -quiet 2> /dev/null" EXIT
	se2_extract "$d/mnt" "$d"
	hdiutil detach "$d/mnt" -quiet
	trap - EXIT
	rmdir "$d/mnt"
	rm "$d/root.dmg"
	touch "$d/.complete"
}

# MARK: device info (over ssh)

function get_boot_info
{
	user_message 'copying ticket'

	ios_ssh cat /dev/disk1 > disk1.bin
	img4 -i disk1.bin -m im4m > /dev/null
	[[ -s im4m ]] || { user_message 'failed to read the onboard IM4M'; exit 1 }

	user_message 'mounting volumes'

	# preboot is disk0s1s6 on the iPhone 7 15.8.8 (the 16 port's proven index; it read /mnt5=FactoryData,
	# /mnt6=preboot). The long hash folder it names is needed for the kernelcache, device tree and AVE paths.
	ios_ssh /sbin/mount_apfs -o ro /dev/disk0s1s6 /mnt6
	preboot_folder="$(ios_ssh cat /mnt6/active)"
	ios_ssh /sbin/umount /mnt6
	[[ -n "$preboot_folder" ]] || { user_message 'failed to get preboot folder name (preboot not at disk0s1s6?)'; exit 1 }

	# build check: iOS 15's system volume is disk0s1s1 (the 16 port's "newfs_apfs disk0s1s1"). Only s1 is read: other
	# slices can be the encrypted Data/User volumes, whose mount hangs on this SEP-less ramdisk. No SystemVersion.plist
	# on s1 = iOS 15 was removed by an earlier install (sys15_removed): warn and go on (an update re-install).
	local build=
	sys15_removed=
	if ios_ssh_try /sbin/mount_apfs -o ro /dev/disk0s1s1 /mnt1 > /dev/null 2>&1
	then
		if ios_ssh_try test -e /mnt1/System/Library/CoreServices/SystemVersion.plist
		then
			ios_ssh cat /mnt1/System/Library/CoreServices/SystemVersion.plist > SystemVersion.plist
			build="$(PlistBuddy -c 'Print :ProductBuildVersion' SystemVersion.plist 2> /dev/null || true)"
		else
			sys15_removed=1
		fi
		ios_ssh /sbin/umount /mnt1
	fi
	if [[ -n "$sys15_removed" ]]
	then
		user_message 'note: the iOS 15 system volume is empty (removed by an earlier install); skipping the 15.8.8 check'
		build=removed-15
	elif [[ -z "$build" ]]
	then
		user_message 'note: could not read the system version; skipping the 15.8.8 check (make sure it IS 15.8.8)'
	elif [[ "$build" != $required_build ]]
	then
		user_message "the iPhone must be on iOS 15.8.8 ($required_build); found '$build'"
		exit 1
	fi

	function swap_8_hex_bytes
	{
		echo "${1:14:2}${1:12:2}${1:10:2}${1:8:2}${1:6:2}${1:4:2}${1:2:2}${1:0:2}"
	}

	ecid="$(swap_8_hex_bytes "$(img4 -i disk1.bin -q ECID)" | sed 's/^0*//;y/abcdef/ABCDEF/')"
	[[ -n "$ecid" ]] || { user_message 'failed to get ecid'; exit 1 }

	user_message "detected $model_string ($model) on $build, ecid $ecid, preboot $preboot_folder"

	persistent_path="${boot_base}_$ecid"
	detect_data_split
}

# vol_name <n>: (ramdisk) the APFS volume name of disk0s1s<n>, read without mounting. apfs.util -p prints the name and
# exits 255 (fsutil's FSUR_RECOGNIZED), so the output is kept whatever the exit code (as in tools/rd17, PORT_LOG RD17 run 3).
# Mounting is not an option for the Data side: without a running SEP an encrypted volume's mount hangs.
function vol_name
{
	local o
	o="$(ios_ssh_try "/System/Library/Filesystems/apfs.fs/apfs.util -p disk0s1s$1 2> /dev/null; true" | tr -d '\r' | head -1)"
	[[ -n "$o" && "$o" != *[Uu]sage* ]] || o="$(ios_ssh_try "/System/Library/Filesystems/apfs.fs/apfs.util -p /dev/disk0s1s$1 2> /dev/null; true" | tr -d '\r' | head -1)"
	[[ "$o" == *[Uu]sage* ]] && o=
	echo "$o"
}

# detect_data_split: (ramdisk) sets $data_split = yes (a volume named "User" exists: Data was already split for 17's
# Enhanced APFS, e.g. by an earlier RD17), no (names readable, no User), or unknown (no name could be read).
function detect_data_split
{
	local n nm names=
	data_split=unknown
	for n in {1..15}
	do
		ios_ssh_try test -e /dev/disk0s1s$n || continue
		nm="$(vol_name $n)"
		[[ -n "$nm" ]] || continue
		names+="s$n=$nm "
		[[ "$nm" == User ]] && data_split=yes
	done
	[[ $data_split == unknown && -n "$names" ]] && data_split=no
	user_message "APFS volumes: ${names:-<names not readable>} -> Data split for 17: $data_split"
}

# mount_fakefs: (ramdisk) mount the installed 17 system volume, the one palera1n boots (nvram p1-fakefs-rootdev), on
# /mnt8 and set $fakefs_dev. Every update install makes a new volume, so its index is not fixed.
function mount_fakefs
{
	fakefs_dev="$(ios_ssh_try /usr/sbin/nvram -p 2>/dev/null | awk '/^p1-fakefs-rootdev/{print $2}' | sed 's/^disk1s/disk0s1s/')"
	[[ -n "$fakefs_dev" ]] || { user_message 'nvram has no p1-fakefs-rootdev: is iOS 17 installed?'; exit 1 }
	ios_ssh /sbin/mount_apfs /dev/$fakefs_dev /mnt8
	ios_ssh test -d /mnt8/private/etc/rc.d || { user_message "no /private/etc/rc.d on $fakefs_dev, is that the 17 system volume?"; exit 1 }
}

# MARK: install-time Mac-side prep

# 17 paths the overlay replaces wholesale (deleted on the new volume before the overlay is extracted)
replace_dirs=(Library/Audio/Plug-Ins/HAL/VirtualAudio.plugin Library/Audio/Tunings/$spoof_up Library/Audio/Tunings/J172)

function build_overlay
{
	user_message 'building the iPhone 7 overlay'

	local src="$deps_path/15files/$size/files"
	local stage="$PWD/overlay"
	rm -rf "$stage"
	mkdir -p "$stage"

	# apfs_invert on the device wants a raw APFS container, not a GPT-wrapped disk image. The IPSW root is a
	# lzfse-compressed (ULFO) full-disk image containing a GPT with one Apple_APFS partition; we extract just
	# that partition into root.dmg. (The 16 port got this from `asr --embed --erase`; the iPad 6 / Pro 2 ports
	# got it for free from an AEA decrypt.) ~5.7 GB; this is what gets scp'd to the device.
	user_message 'extracting the APFS container from the 17 root image (apfs_invert needs a raw APFS blob)'
	rm -f root.dmg
	local src_disk apfs_slice
	src_disk="$(hdiutil attach -readonly -nomount -noverify -noautoopen "$deps_path/17images/root.dmg" 2> /dev/null | awk '{print $1}' | head -1)"
	[[ -n "$src_disk" ]] || { user_message 'failed to attach the 17 root image'; exit 1 }
	trap "hdiutil detach '$src_disk' -quiet 2> /dev/null" EXIT
	apfs_slice="$(diskutil list "$src_disk" | awk '/Apple_APFS/ {print "/dev/"$NF}' | head -1)"
	[[ -n "$apfs_slice" && -e "$apfs_slice" ]] || { user_message "could not find the Apple_APFS slice inside $src_disk"; exit 1 }
	dd if="$apfs_slice" of=root.dmg bs=1m 2> /dev/null
	hdiutil detach "$src_disk" -quiet
	trap - EXIT
	# verify: NXSB magic at offset 32
	[[ "$(xxd -s 32 -l 4 -p root.dmg)" == '4e585342' ]] || { user_message 'extracted root.dmg does not start with an APFS container'; exit 1 }

	mkdir -p rootmnt
	hdiutil attach -readonly -nobrowse -noautoopen -mountpoint rootmnt root.dmg > /dev/null
	trap 'hdiutil detach rootmnt -quiet 2> /dev/null' EXIT

	# multitouch firmware (17's root has no usr/share/firmware/multitouch at all)
	mkdir -p "$stage/usr/share/firmware"
	cp -a "$src/usr/share/firmware/multitouch" "$stage/usr/share/firmware/"

	# Wi-Fi firmware for the iPhone 7's BCM4355 C0 (17 ships only C-4355__s-C1); signature check skipped by
	# wlan.factory=1, as in the 16 port. The C0 folder carries its own per-board P-<board>.txt configs. (17's dext
	# PlatformConfig/iOS only has the iPad's rudder* plists; see the TODO in the header.)
	local fw=System/Library/DriverExtensions/com.apple.DriverKit-AppleBCMWLAN.dext/Firmware
	mkdir -p "$stage/$fw"
	cp -a "$src/usr/share/firmware/wifi/C-4355__s-C0" "$stage/$fw/"

	# camera: the iPhone 7's 15 capture plist, with the keys the 16 port added (freezes without them on 16),
	# in the J171/J172 folders and the <model_dir> folder (below). The 7 Plus keeps its telephoto and dual entries
	# (plist17.py converts them; camfix gives D11/D111 the XS row), so 2x uses the real telephoto.
	local cm=System/Library/PrivateFrameworks/CMCapture.framework
	cp "$src/$cm/$model_dir/AVCaptureSession.plist" AVCaptureSession.plist
	if [[ $size == 7 ]]
	then
		PlistBuddy AVCaptureSession.plist -c 'add AVCaptureDevices:0:stillImageNoiseReductionAndFusionScheme integer 2' 2> /dev/null || true
		PlistBuddy AVCaptureSession.plist -c 'add AVCaptureDevices:1:stillImageNoiseReductionAndFusionScheme integer 2' 2> /dev/null || true
	else
		PlistBuddy AVCaptureSession.plist -c 'add AVCaptureDevices:0:stillImageNoiseReductionAndFusionScheme integer 2' 2> /dev/null || true
		PlistBuddy AVCaptureSession.plist -c 'add AVCaptureDevices:2:PortraitEffectsMatteMainImageDownscalingFactor integer 2' 2> /dev/null || true
		PlistBuddy AVCaptureSession.plist -c 'delete AVCaptureDevices:2:MultiStream:AVCaptureDeviceFormats:12MP:StereoFusionSupported' 2> /dev/null || true
		PlistBuddy AVCaptureSession.plist -c 'add AVCaptureDevices:3:stillImageNoiseReductionAndFusionScheme integer 2' 2> /dev/null || true
	fi
	# 17 names each device by uniqueName instead of 15's uniqueID/modelID/position/localizedName (tools/camfix/plist17.py)
	python3 -I "$P/tools/camfix/plist17.py" AVCaptureSession.plist AVCaptureSession.plist > /dev/null || { user_message 'camera plist conversion failed'; exit 1 }
	mkdir -p "$stage/$cm/$spoof_up" "$stage/$cm/J172" "$stage/$cm/$model_dir"
	cp AVCaptureSession.plist "$stage/$cm/$spoof_up/"
	cp AVCaptureSession.plist "$stage/$cm/J172/"
	# On 17 hw.model is the real board (e.g. D101AP) and CMCapture's FigCaptureGetModelSpecificName takes hw.model minus
	# "AP"/"DEV" as the folder name, so without a <model_dir> folder mediaserverd had 0 capture sources (black camera).
	# CameraSetup.plist: the iPad 7's (J171), with tuning entries for this model's sensors copied from the iPad's
	# (tools/camfix/setup17.py). The sensor IDs come from the model's own iOS 15 CameraSetup.plist (iPhone 7: back 0x0303,
	# front 0x0314; 7 Plus: plus its telephoto), from the 15 root image. Without the entries the
	# rear camera's multi-frame noise reduction has no noise model and the Camera app hangs after taking a photo.
	cp AVCaptureSession.plist "$stage/$cm/$model_dir/"
	local cs15="$src/$cm/$model_dir/CameraSetup.plist"
	[[ -s "$cs15" ]] || { cs15=; user_message "note: no iOS 15 CameraSetup.plist for $model_dir; using the iPhone 7 sensor IDs"; }
	python3 -I "$P/tools/camfix/setup17.py" "rootmnt/$cm/J171/CameraSetup.plist" "$stage/$cm/$model_dir/CameraSetup.plist" ${cs15:+"$cs15"} > /dev/null \
		|| { user_message 'camera tuning plist failed'; exit 1 }
	# panorama: ACTFramework reads <hw.model minus AP/DEV>/firebreak-Configuration.plist from its bundle; with no D101
	# folder ACT_CopyDefaultConfigurationForPanorama returns NULL, no panorama processor is made and the Camera app dies
	# laying out the panorama view (CALayer bounds NaN). The iPad 7's (same A10 ISP) is used with the iPhone 7's 12MP rear
	# frame size and the 12MP panorama width (16382, as on the SE 2).
	local act=System/Library/PrivateFrameworks/ACTFramework.framework
	mkdir -p "$stage/$act/$model_dir"
	cp "rootmnt/$act/J171/firebreak-Configuration.plist" "$stage/$act/$model_dir/"
	for kv in ACTFrameWidth:4032 ACTFrameHeight:3024 ACTPanoramaMaxWidth:16382; do
		PlistBuddy "$stage/$act/$model_dir/firebreak-Configuration.plist" -c "set ${kv%%:*} ${kv#*:}" || { user_message 'panorama plist failed'; exit 1 }
	done

	# audio: 15's VirtualAudio.plugin (routing info for the iPhone 7 / 7 Plus) and Nicole's feature flags to load
	# the 15 speaker protection model, as in the 16 port.
	mkdir -p "$stage/Library/Audio/Plug-Ins/HAL" "$stage/System/Library/FeatureFlags/Domain"
	cp -a "$src/Library/Audio/Plug-Ins/HAL/VirtualAudio.plugin" "$stage/Library/Audio/Plug-Ins/HAL/"
	cp rootmnt/System/Library/FeatureFlags/Domain/VirtualAudio.plist VirtualAudio.plist
	PlistBuddy VirtualAudio.plist -c 'delete siri_ducking_for_speaker' 2> /dev/null || true
	PlistBuddy VirtualAudio.plist -c 'delete siri_recording_flexibility' 2> /dev/null || true
	cp VirtualAudio.plist "$stage/System/Library/FeatureFlags/Domain/"

	# audio tunings: this model's 15 folder, with J171/J172 as links to it (DT spoof)
	mkdir -p "$stage/Library/Audio/Tunings"
	cp -a "$src/Library/Audio/Tunings/$model_dir" "$stage/Library/Audio/Tunings/"
	ln -s "$model_dir" "$stage/Library/Audio/Tunings/$spoof_up"
	ln -s "$model_dir" "$stage/Library/Audio/Tunings/J172"
	# 17 haptic server needs the DefaultWithFullStrength locality (ringtones/previews play with it); derive it from
	# this model's own layers, the way the SE 2 17 config does (tools/haptics_fullstrength.py, PORT_LOG 2026-12-07)
	python3 -I "$P/tools/haptics_fullstrength.py" "$stage/Library/Audio/Tunings/$model_dir/Haptics/hapticengineconfig.plist" || { user_message "haptics_fullstrength failed"; exit 1 }

	# iPhone files from the SE 2 17.7 root (deps/se2/root, get_se2_files; list in artifacts/se2_files.txt), additive only:
	# - KBLayouts_iPhone.dat: the iPad userland ships only KBLayouts_iPad.dat, so UIKit (phone idiom) got no layout and the
	#   on-screen keyboard was dead (PORT_LOG 2026-12-07)
	# - wallpapers: with the iPhone identity WallpaperKit and the poster extensions look for ~iphone data (PosterBoard/
	#   CollectionsPoster crash-looped, Kaleidoscope drew black, Astronomy had no planets): /Library/Wallpaper,
	#   KaleidoscopePoster art, NanoUniverse and NanoTimeKit art (PORT_LOG 2026-12-07/08)
	# - the 460 ~iphone resources the iPad root has no copy of (Control Center
	#   DefaultModuleSettings~iphone, SpringBoard DefaultIconState~iphone, Settings bundles, CoreTelephony strings,
	#   Touch ID tutorial, MobileIcons, ProductDocuments; no Mach-Os or sealed bundles)
	# - ProgressUI apple-logo*~iphone.png: the boot/update progress screen drew no logo without them (LOGO_FIX)
	# Carrier Bundles/iPhone, in the same folder, goes in through build_cell_overlay.
	local se2="$deps_path/se2"
	[[ -e "$se2/.complete" ]] || { user_message 'missing deps/se2 (SE 2 17.7 files)'; exit 1 }
	tar --no-mac-metadata -cf - -C "$se2/root" --exclude './System/Library/Carrier Bundles' . | tar -xf - -C "$stage" \
		|| { user_message 'copying the SE 2 files failed'; exit 1 }

	# iPhone apps the iPad userland lacks: Phone (MobilePhone.app + voicemail appex) and Wallet (Passbook.app + 3 appex) from the
	# SE 2 17.7 root, translated arm64e -> arm64 by get_se2_files with tools/e2a/e2a_app.sh (PAC ops rewritten in place, chained
	# fixups converted, cpusubtype ALL, re-signed ad hoc with Apple's entitlements).
	# lsd registers /Applications after the update; if an app is missing, register it on the live phone with
	# uicache -p /Applications/<app> run through launchd (uicache over plain SSH can't reach lsd). PORT_LOG 2026-12-08 "iPhone apps".
	tar --no-mac-metadata -cf - -C "$se2/apps" . | tar -xf - -C "$stage" || { user_message 'copying the iPhone apps failed'; exit 1 }

	# Journal (PORT_LOG 2026-12-08 "iPhone apps, part 2: Journal"). Its frameworks (Moments, MomentsOnboardingAndSettings,
	# MomentsData) exist only in the SE 2's dyld cache, so artifacts/journal_se2_17.7_a10.tar.gz is pre-built (13 MB):
	# extracted from the SE 2 17.7 cache with Tools/dyldex_fb.py -> Tools/uncache.py -> e2a -> Tools/swift_relfix.py ->
	# Tools/objc_flagfix.py -> Tools/objc_rofix.py -> Tools/seladd_fix.py -> Tools/catimp_fix.py (Tools/cache_xplant.sh;
	# rebuilt 2026-12-09), plus Journal.app, MomentsUIService.app, momentsd, moments.momd, the
	# notification bundle, feature flags, the Settings and iCloud bundles, all arm64, ad hoc signed. iOS 17 launchd only runs
	# services listed in the signed xpc/launchd.plist, so momentsd and MomentsUIService are registered at every boot by
	# rc.d/launchreg.sh + /usr/share/launchreg/launchreg (tools/launchreg: one respawn of fseventsd with launchd's bootstrap
	# port runs launchctl bootstrap for each line of launchreg.cmd, then execs the real fseventsd).
	local jt="$artifacts_path/journal_se2_17.7_a10.tar.gz" lr="$P/tools/launchreg"
	[[ -s "$jt" && -s "$artifacts_path/launchreg" && -s "$lr/launchreg.sh" && -s "$lr/launchreg.cmd" ]] \
		|| { user_message 'missing the Journal artifacts (artifacts/journal_se2_17.7_a10.tar.gz, artifacts/launchreg, tools/launchreg)'; exit 1 }
	tar -xzf "$jt" -C "$stage" || { user_message 'copying Journal failed'; exit 1 }
	mkdir -p "$stage/usr/share/launchreg" "$stage/private/etc/rc.d"
	cp "$artifacts_path/launchreg" "$stage/usr/share/launchreg/launchreg"
	cp "$lr/launchreg.cmd" "$stage/usr/share/launchreg/launchreg.cmd"
	cp "$lr/launchreg.sh" "$stage/private/etc/rc.d/launchreg.sh"
	chmod 755 "$stage/usr/share/launchreg/launchreg" "$stage/private/etc/rc.d/launchreg.sh"
	chmod 644 "$stage/usr/share/launchreg/launchreg.cmd"

	# Apple Watch app (PORT_LOG 2026-12-09 "Watch"): the SE 2's Bridge.app (/Applications) with ~190 daemons, plug-ins and
	# bundles translated by e2a and 38 frameworks/face bundles from its dyld cache, built by get_se2_files with
	# tools/watch/build_watch.sh into deps/se2/watch. Reaches the pairing screen and renders the face gallery; pairing is
	# untested. /usr/lib/xpcmach.dylib bridges the face snapshot XPC service to a Mach service, /usr/lib/a10dispatch.dylib
	# lets two faces' Metal compute run on the A10 (tools/xpcmach, tools/a10dispatch). Its 30 launchd jobs aren't in the
	# signed launchd.plist, so launchreg registers them at boot (tools/watch/launchreg_watch.cmd).
	local wt="$se2/watch" wd="$P/tools/watch"
	[[ -e "$wt/.complete" && -s "$artifacts_path/xpcmach.dylib" && -s "$artifacts_path/a10dispatch.dylib" && -s "$wd/launchreg_watch.cmd" ]] \
		|| { user_message 'missing the Watch files (deps/se2/watch, artifacts/xpcmach.dylib, artifacts/a10dispatch.dylib)'; exit 1 }
	tar --no-mac-metadata -cf - -C "$wt" --exclude ./.complete . | tar -xf - -C "$stage" || { user_message 'copying the Watch files failed'; exit 1 }
	mkdir -p "$stage/usr/lib"
	cp "$artifacts_path/xpcmach.dylib" "$artifacts_path/a10dispatch.dylib" "$stage/usr/lib/"
	chmod 755 "$stage/usr/lib/xpcmach.dylib" "$stage/usr/lib/a10dispatch.dylib"
	cat "$wd/launchreg_watch.cmd" >> "$stage/usr/share/launchreg/launchreg.cmd"

	# boot/update logos at this model's scale: the SE 2 has only @2x (4.7"); the 7 Plus screen is @3x, so the data migration
	# screen drew no logo. The model's own 15.8.8 apple-logo*~iphone.png fill in what the SE 2 lacks (cp -n: SE 2 files win).
	local pui=System/Library/PrivateFrameworks/ProgressUI.framework
	if ls "$src/$pui"/apple-logo*~iphone.png > /dev/null 2>&1
	then
		mkdir -p "$stage/$pui"
		cp -n "$src/$pui"/apple-logo*~iphone.png "$stage/$pui/" 2> /dev/null || true
		chmod 644 "$stage/$pui"/apple-logo*~iphone.png
	else
		user_message 'note: no iOS 15 ProgressUI logos (old deps/15files cache?); the 7 Plus progress screen may have no logo'
	fi

	# 5.5" wallpaper bundles: each file wallpaper declares one logicalScreenClass, and the SE 2 ships only 375w-667h@2x~iphone
	# (iOS 17 has no 414w-736h@3x devices), so on the 7 Plus WallpaperKit found no iOS 17 / Clownfish wallpaper. The art is not
	# sized to the screen (CA layers of 1700x1300 / 1786x1786), so a copy renamed and re-declared for 414w-736h@3x serves it.
	if [[ "$size" == 7p ]]
	then
		local wc="$stage/Library/Wallpaper/Collections" w d f
		for w in "$wc"/*~iphone.wallpaperCollection/Wallpapers/*-375w-667h@2x~iphone.wallpaper(N)
		do
			d=${w//-375w-667h@2x~iphone/-414w-736h@3x~iphone}
			[[ -e "$d" ]] && continue
			cp -R "$w" "$d"
			for f in "$d"/*-375w-667h@2x~iphone.*(N); do mv "$f" "${f//-375w-667h@2x~iphone/-414w-736h@3x~iphone}"; done
			plutil -convert xml1 "$d/Wallpaper.plist" && sed -i '' 's/375w-667h@2x~iphone/414w-736h@3x~iphone/g' "$d/Wallpaper.plist" \
				&& plutil -convert binary1 "$d/Wallpaper.plist" || { user_message '5.5" wallpaper copy failed'; exit 1 }
		done
	fi

	# Nicole's thermal plists (prevent extreme slowdowns, or overheating if simply deleted). thermalmonitord loads
	# /System/Library/ThermalMonitor/<hw.model>-Info.plist, and hw.model is the real board (D101AP...) now that the DT
	# isn't renamed, so it goes in under that name (J171/J172 copies kept). Battery health: 17 keys batteryParams by
	# battery ChemID, and Nicole's (iPhone 8) table only knows the iPhone 8 chemistries, with fallback -1 = UPO
	# threshold 10000 (never). The fallback becomes this model's own 15.8.8 value, contextualClampParams:
	# UPOMitigationsThresholdWRa (iPhone 7: 333), read from its 15 thermal plist (15 root image),
	# so any battery of the model is covered (this iPhone 7: ChemID 14385). PORT_LOG 2026-12-08.
	local thermal=D20AP-Info.plist
	[[ $size == 7p ]] && thermal=D21AP-Info.plist
	local tdir="$stage/System/Library/ThermalMonitor"
	mkdir -p "$tdir"
	cp "$artifacts_path/thermal monitor/$thermal" "$tdir/${(U)model}-Info.plist"
	local t15="$src/System/Library/ThermalMonitor/${model_dir}AP-Info.plist" upo=
	[[ -s "$t15" ]] && upo="$(PlistBuddy -c 'Print :contextualClampParams:UPOMitigationsThresholdWRa' "$t15" 2> /dev/null || true)"
	if [[ "$upo" == <-> ]]
	then
		PlistBuddy -c "Set :contextualClampParams:batteryParams:UPOMitigationsThresholdWRa:-1 $upo" "$tdir/${(U)model}-Info.plist" || { user_message 'thermal plist battery edit failed'; exit 1 }
		user_message "battery health: UPO threshold fallback $upo (from the ${model_dir} iOS 15 thermal plist)"
	else
		user_message "note: no iOS 15 UPO threshold for ${model_dir}; battery health keeps the ${thermal%%-*} table (fallback 10000)"
	fi
	cp "$artifacts_path/thermal monitor/$thermal" "$tdir/${spoof_up}AP-Info.plist"
	cp "$artifacts_path/thermal monitor/$thermal" "$tdir/J172AP-Info.plist"

	# staged_system_apps mover: palera1n's jbinit runs this once at first boot
	mkdir -p "$stage/private/etc/rc.d"
	cat > "$stage/private/etc/rc.d/move_staged_apps.sh" <<'EOF'
#!/cores/binpack/bin/sh
set -e
/sbin/mount -uw /
/cores/binpack/bin/rm -rf /private/var/staged_system_apps
/cores/binpack/bin/mv /staged_system_apps /private/var
/cores/binpack/bin/rm /private/etc/rc.d/move_staged_apps.sh
EOF
	chmod 755 "$stage/private/etc/rc.d/move_staged_apps.sh"

	# 7 Plus telephoto: mediaserverd caches its camera source list in the Data volume's com.apple.cameracapture.volatile.plist,
	# keyed only by the build (21H16). A 7 Plus that already ran 17 with the single-camera list keeps it across reinstalls
	# and reboots, so 2x never finds the telephoto. This one-shot rc.d script drops the cache at first boot (it rebuilds).
	if [[ "$size" == 7p ]]
	then
		cat > "$stage/private/etc/rc.d/camcache_reset.sh" <<'EOF'
#!/cores/binpack/bin/sh
/cores/binpack/bin/rm -f /private/var/mobile/Library/Preferences/com.apple.cameracapture.volatile.plist
/sbin/mount -uw /
/cores/binpack/bin/rm -f /private/etc/rc.d/camcache_reset.sh
EOF
		chmod 755 "$stage/private/etc/rc.d/camcache_reset.sh"
	fi

	# cellular: bbspoof + CommCenter slot swap, iPhone carrier/country bundles, Settings cellular strings
	build_cell_overlay rootmnt/$cc_rel rootmnt/$loc_rel "$stage"

	# FairPlay: the iPad userland's fairplayd.A2 makes SAP setup data Apple's server rejects on iPhone hardware
	# (fpinit signSapSetup HTTP 500: Weather, Stocks, Maps weather...). iPhones run fairplayd.H2. Until 2026-12-11 this
	# was the iOS 16.6.1 iPhone 8 H2 (plain arm64); the 18 port found that it can't decrypt App Store apps (they close
	# at launch), so now it's the SE 2 17.7 H2 translated by e2a (se2_extract, deps/se2/fairplay). It runs as
	# /usr/sbin/fairplayd.A2 under the A2 launchd job; the stock A2 is kept as fairplayd.A2.orig.
	local fp_h2="$deps_path/se2/fairplay/fairplayd.H2"
	[[ -s "$fp_h2" ]] || { user_message 'missing deps/se2/fairplay/fairplayd.H2 (SE 2 17.7 fairplayd, built by get_se2_files)'; exit 1 }
	mkdir -p "$stage/usr/sbin"
	codesign -d --entitlements :- rootmnt/usr/sbin/fairplayd.A2 > fp_ents.plist 2> /dev/null
	cp "$fp_h2" "$stage/usr/sbin/fairplayd.A2"
	chmod u+w "$stage/usr/sbin/fairplayd.A2"
	codesign -f -s - -i com.apple.fairplayd.H2 --entitlements fp_ents.plist --generate-entitlement-der "$stage/usr/sbin/fairplayd.A2" 2> /dev/null || { user_message 'codesign of fairplayd.H2 failed'; exit 1 }
	cp rootmnt/usr/sbin/fairplayd.A2 "$stage/usr/sbin/fairplayd.A2.orig"
	chmod 555 "$stage/usr/sbin/fairplayd.A2" "$stage/usr/sbin/fairplayd.A2.orig"
	rm fp_ents.plist

	# Battery health (Settings > Battery > Battery Health), two patched daemons, stock copies kept as .orig.
	# powerd: its battery-health code matches IOServiceMatching("AppleSmartBattery"); the iPhone 7's battery is
	#   AppleARMPMUCharger (an IOPMPowerSource), so capacity read as 0. tools/powerdfix renames the match class.
	# thermalmonitord: picks a per-board product class by a hash of hw.model; there is none for D101/D111/D10/D11, so
	#   the product stayed nil and the contextual clamp never posted batteryHealth.p0Threshold/UPOAware (nor did any
	#   thermal mitigation run). tools/thermalfix sends those boards to the generic CommonProduct. PORT_LOG 2026-12-08.
	local pd=System/Library/CoreServices/powerd.bundle/powerd tm=usr/libexec/thermalmonitord bin id
	for bin id in $pd com.apple.powerd $tm com.apple.thermalmonitord; do
		mkdir -p "$stage/${bin:h}"
		codesign -d --entitlements :- "rootmnt/$bin" > bin_ents.plist 2> /dev/null
		if [[ $bin == $pd ]]; then python3 -I "$P/tools/powerdfix/patch_powerd.py" "rootmnt/$bin" "$stage/$bin" > /dev/null
		else python3 -I "$P/tools/thermalfix/patch_thermalmonitord.py" "rootmnt/$bin" "$stage/$bin" > /dev/null; fi \
			|| { user_message "patch of ${bin:t} failed"; exit 1 }
		codesign -f -s - -i $id --entitlements bin_ents.plist --generate-entitlement-der "$stage/$bin" 2> /dev/null \
			|| { user_message "codesign of ${bin:t} failed"; exit 1 }
		cp "rootmnt/$bin" "$stage/$bin.orig"
		chmod 755 "$stage/$bin" "$stage/$bin.orig"
	done
	rm bin_ents.plist

	# Siri: corespeechd's com.apple.sensorkit.writer.allow (speechMetrics/speechEmotion/soundDetection .siri) makes
	# libAudioIssueDetector (ADAM) add a SensorKit writer to Siri's recording node. The iPad userland has no
	# SensorKit.framework (weak import -> NULL constant), so -[ADAMSRSensorWriter initWithSensorType:bundleIdentifier:]
	# segfaulted corespeechd on every Siri request and Siri got no audio (error 221). Re-signed ad hoc with its own
	# entitlements minus that key; stock copy kept as .orig. PORT_LOG 2026-12-09.
	local csd=System/Library/PrivateFrameworks/CoreSpeech.framework/corespeechd
	mkdir -p "$stage/${csd:h}"
	codesign -d --entitlements :- "rootmnt/$csd" > csd_ents.plist 2> /dev/null
	PlistBuddy -c 'Delete :com.apple.sensorkit.writer.allow' csd_ents.plist > /dev/null 2>&1 \
		|| { user_message 'could not edit corespeechd entitlements'; exit 1 }
	cp "rootmnt/$csd" "$stage/$csd"
	chmod u+w "$stage/$csd"
	codesign -f -s - -i com.apple.corespeechd --entitlements csd_ents.plist --generate-entitlement-der "$stage/$csd" 2> /dev/null \
		|| { user_message 'codesign of corespeechd failed'; exit 1 }
	cp "rootmnt/$csd" "$stage/$csd.orig"
	chmod 755 "$stage/$csd" "$stage/$csd.orig"
	rm csd_ents.plist

	# Camera: the iPadOS AVFCapture AVGestalt table has no D10x/D11x row, so the Camera app showed no rear camera and
	# no video modes. camfix.dylib (tools/camfix, built by its build.sh into artifacts/camfix.dylib) rewrites the iPhone
	# SE 2 (D79) row's board group to "D79-D10-D101-D11-D111" (one rear camera with flash, 4K, plain front camera), and on
	# the 7 Plus the XS (D321) row to "D321-D11-D111" (wide + 2x telephoto; TrueDepth, Smart HDR, Portrait, 60 fps front off).
	# Loaded only into Camera.app through an LC_LOAD_WEAK_DYLIB (tools/camfix/addlc.py); Camera is re-signed with its
	# own entitlements. Here Camera.app is on the system volume (/Applications), so no boot-time swap is needed.
	local camfix="$artifacts_path/camfix.dylib" cam=Applications/Camera.app/Camera
	[[ -s "$camfix" ]] || { user_message 'missing artifacts/camfix.dylib (build with tools/camfix/build.sh)'; exit 1 }
	mkdir -p "$stage/usr/lib" "$stage/${cam:h}"
	cp "$camfix" "$stage/usr/lib/camfix.dylib"
	chmod 755 "$stage/usr/lib/camfix.dylib"
	codesign -d --entitlements :- "rootmnt/$cam" > cam_ents.plist 2> /dev/null
	python3 -I "$P/tools/camfix/addlc.py" "rootmnt/$cam" "$stage/$cam" /usr/lib/camfix.dylib > /dev/null \
		|| { user_message 'camfix load command for Camera failed'; exit 1 }
	codesign -f -s - -i com.apple.camera --entitlements cam_ents.plist --generate-entitlement-der "$stage/$cam" 2> /dev/null \
		|| { user_message 'codesign of Camera failed'; exit 1 }
	chmod 775 "$stage/$cam"
	rm cam_ents.plist

	# Wi-Fi SSH (what SSH_INSTALL=1 adds to an installed system): palera1n's jbinit runs rc.d/zz_sshd.sh at boot, which
	# starts the binpack dropbear on port 2222 with key auth (artifacts/portssh_key, made on first run, never shipped) and makes its host key in
	# /portdiag/ssh on first boot. /bin/sh -> the binpack sh is root's login shell (iOS 17 has none). The live tools
	# need this.
	[[ -s "$artifacts_path/portssh_key.pub" && -s "$artifacts_path/sshd.sh" ]] || { user_message 'missing artifacts/portssh_key.pub or sshd.sh'; exit 1 }
	mkdir -p "$stage/portdiag/ssh" "$stage/bin"
	cp "$artifacts_path/portssh_key.pub" "$stage/portdiag/ssh/authorized_keys"
	chmod 644 "$stage/portdiag/ssh/authorized_keys"
	cp "$artifacts_path/sshd.sh" "$stage/private/etc/rc.d/zz_sshd.sh"
	chmod 755 "$stage/private/etc/rc.d/zz_sshd.sh"
	[[ -e rootmnt/bin/sh ]] || ln -s /cores/binpack/bin/sh "$stage/bin/sh"

	# Motion/compass (PORT_LOG 2026-12-07/08). The AOP firmware stays the iOS 15 one (it also runs haptics, audio, the
	# button). locspoof.dylib (tools/locspoof) is loaded only into locationd through an LC_LOAD_WEAK_DYLIB
	# (tools/locspoof/add_weak_dylib.py): it gives locationd an iPhone SE 2 model (target from /private/var/db/locspoof,
	# default se2; the iPad identity crashes it on the missing GNSS stack). On the Qualcomm D10/D11 the default is the
	# Qualcomm iPhone 8 (D20): the SE 2 identity starts locationd's Intel modem client, which hangs it there (Maps/Compass
	# killed at launch); D20 picks the Qualcomm modem path and its built-in GPS. retries AOP commands the old firmware rejects
	# at a shorter size (configure 0x06 65 -> 54), and converts the old reports locationd would drop (device motion 88
	# -> 100, CompassCalibration 77 -> 89). Stock locationd kept as locationd.orig.
	# dmfix.dylib (tools/dmfix) is for the iOS 15 Compass app, which is on the Data volume (kept by the update install)
	# and loads /usr/lib/dmfix.dylib through a weak LC (stock binary in /var/root/compass_orig; see compass_dmfix.sh below).
	# Compass patch for a phone that never had it: rc.d/compass_dmfix.sh (artifacts/compass_dmfix.sh) swaps a patched Compass
	# binary + CodeResources into the Data volume's Compass.app at boot, only if that binary is the exact iOS 15.8.8 one
	# (CDHash check). Already patched or unknown: left alone. The patched one is made here from the 15 root's Compass.app:
	# weak LC for /usr/lib/dmfix.dylib, bundle re-signed ad hoc with Apple's entitlements; the stock CDHash goes into the script.
	local capp=( "$src"/private/var/staged_system_apps/Compass.app(N/) "$src"/Applications/Compass.app(N/) )
	if (( $#capp ))
	then
		local cw="$PWD/compass_build" stock_cd
		rm -rf "$cw"; mkdir -p "$cw"
		cp -R "$capp[1]" "$cw/Compass.app"
		stock_cd=$(codesign -dvvv "$capp[1]/Compass" 2>&1 | sed -n 's/^CDHash=//p')
		codesign -d --entitlements :- "$capp[1]/Compass" > "$cw/ents.plist" 2> /dev/null
		python3 -I "$P/tools/locspoof/add_weak_dylib.py" "$capp[1]/Compass" "$cw/Compass.app/Compass" /usr/lib/dmfix.dylib > /dev/null \
			|| { user_message 'dmfix load command for Compass failed'; exit 1 }
		codesign -f -s - -i com.apple.compass --entitlements "$cw/ents.plist" --generate-entitlement-der "$cw/Compass.app" 2> /dev/null \
			|| { user_message 'codesign of Compass.app failed'; exit 1 }
		[[ -n "$stock_cd" ]] || { user_message 'no CDHash for the stock Compass'; exit 1 }
		mkdir -p "$stage/usr/share/dmfix/compass"
		cp "$cw/Compass.app/Compass" "$stage/usr/share/dmfix/compass/Compass"
		cp "$cw/Compass.app/_CodeSignature/CodeResources" "$stage/usr/share/dmfix/compass/CodeResources"
		sed "s/^STOCK=.*/STOCK=$stock_cd/" "$artifacts_path/compass_dmfix.sh" > "$stage/private/etc/rc.d/compass_dmfix.sh"
		chmod 755 "$stage/usr/share/dmfix/compass/Compass" "$stage/private/etc/rc.d/compass_dmfix.sh"
		chmod 644 "$stage/usr/share/dmfix/compass/CodeResources"
		rm -rf "$cw"
	else
		user_message 'note: no Compass.app in the iOS 15 files (old deps/15files cache?); the Compass app patch is skipped'
	fi

	local locspoof="$artifacts_path/locspoof.dylib" dmfix="$artifacts_path/dmfix.dylib" ld=usr/libexec/locationd
	[[ -s "$locspoof" && -s "$dmfix" ]] || { user_message 'missing artifacts/locspoof.dylib or dmfix.dylib (build tools/locspoof, tools/dmfix)'; exit 1 }
	mkdir -p "$stage/usr/lib" "$stage/${ld:h}"
	cp "$locspoof" "$stage/usr/lib/locspoof.dylib"
	cp "$dmfix" "$stage/usr/lib/dmfix.dylib"
	chmod 755 "$stage/usr/lib/locspoof.dylib" "$stage/usr/lib/dmfix.dylib"
	codesign -d --entitlements :- "rootmnt/$ld" > ld_ents.plist 2> /dev/null
	python3 -I "$P/tools/locspoof/add_weak_dylib.py" "rootmnt/$ld" "$stage/$ld" /usr/lib/locspoof.dylib > /dev/null \
		|| { user_message 'locspoof load command for locationd failed'; exit 1 }
	codesign -f -s - -i com.apple.locationd --entitlements ld_ents.plist --generate-entitlement-der "$stage/$ld" 2> /dev/null \
		|| { user_message 'codesign of locationd failed'; exit 1 }
	cp "rootmnt/$ld" "$stage/$ld.orig"
	chmod 755 "$stage/$ld" "$stage/$ld.orig"
	rm ld_ents.plist

	hdiutil detach rootmnt -quiet
	trap - EXIT
	rmdir rootmnt

	tar --no-mac-metadata --uid 0 --gid 0 --uname root --gname wheel -cf overlay.tar -C "$stage" .
	rm -rf "$stage"
}

# MARK: cellular (PORT_LOG 2026-12-08)

cc_rel=System/Library/Frameworks/CoreTelephony.framework/Support/CommCenter
loc_rel=System/Library/PrivateFrameworks/SettingsCellularUI.framework/Cellular.loctable
cell_bundles="$deps_path/se2/root/System/Library/Carrier Bundles/iPhone"   # SE 2 17.7 (21H16), get_se2_files

# build_cell_overlay <stock 17.7 CommCenter> <stock 17.7 Cellular.loctable> <stage dir>: puts the system-volume side
# of the cellular setup into <stage dir> (Mac side, no device needed):
#   usr/lib/bbspoof.dylib    the CommCenter-only radio spoof (tools/bbspoof; prebuilt copy in artifacts/), ad-hoc signed
#   CommCenter               stock binary with its weak /usr/appleinternal/lib/liblinkguard.dylib load command rewritten
#                            to /usr/lib/bbspoof.dylib (same LC count and ordinals, so bbspoof initializes first), re-signed
#                            ad-hoc with the original entitlements; the stock one is kept as CommCenter.orig
#   Carrier Bundles/iPhone   the SE 2's iPhone carrier bundles (deps/se2): Default.bundle (CarrierDefault: localization tables,
#                            SID/TS25 tables) plus the carrier set. The iPad userland has only Carrier Bundles/iPad.
#                            Newer OTA bundles on the data volume still win over these.
#   CountryBundles/iPhone    -> iPad (CommCenter, now an iPhone, looks up CountryBundles/iPhone)
#   Cellular.loctable        plain <loc> tables added (tools/loctable_iphone.py); the stock one kept as .ipad
function build_cell_overlay
{
	local cc_src="$1" loc_src="$2" stage="$3"
	local spoof_dylib="$artifacts_path/bbspoof.dylib"
	[[ -s "$spoof_dylib" ]] || { user_message 'missing artifacts/bbspoof.dylib (build tools/bbspoof, see README)'; exit 1 }
	[[ -d "$cell_bundles/Default.bundle" ]] || { user_message 'missing deps/se2 Carrier Bundles/iPhone (SE 2 17.7)'; exit 1 }

	mkdir -p "$stage/usr/lib" "$stage/${cc_rel:h}" "$stage/${loc_rel:h}" "$stage/System/Library/Carrier Bundles" "$stage/System/Library/CountryBundles"

	cp "$spoof_dylib" "$stage/usr/lib/bbspoof.dylib"
	codesign -f -s - "$stage/usr/lib/bbspoof.dylib" 2> /dev/null || { user_message 'codesign of bbspoof.dylib failed'; exit 1 }
	chmod 755 "$stage/usr/lib/bbspoof.dylib"

	codesign -d --entitlements :- "$cc_src" > cc_ents.plist 2> /dev/null
	PlistBuddy -c 'Print :application-identifier' cc_ents.plist > /dev/null 2>&1 || { user_message 'could not read CommCenter entitlements'; exit 1 }
	python3 -I "$P/tools/bbspoof/swap_dylib_path.py" "$cc_src" "$stage/$cc_rel" /usr/appleinternal/lib/liblinkguard.dylib /usr/lib/bbspoof.dylib > /dev/null || { user_message 'CommCenter slot swap failed'; exit 1 }
	codesign -f -s - --entitlements cc_ents.plist --generate-entitlement-der "$stage/$cc_rel" 2> /dev/null || { user_message 'codesign of CommCenter failed'; exit 1 }
	cp "$cc_src" "$stage/$cc_rel.orig"
	chmod 755 "$stage/$cc_rel" "$stage/$cc_rel.orig"
	rm cc_ents.plist

	cp -a "$cell_bundles" "$stage/System/Library/Carrier Bundles/"
	ln -s iPad "$stage/System/Library/CountryBundles/iPhone"

	# Intel: the iPhone 7 carrier PRIs and the Default.bundle GRI from 15.8.8 (deps/15files, get_files), which bbspoof
	# feeds to CommCenter. Without them 17 pushes neither and an ICE16 modem that never got them from 15 stays on 3G
	# (ported from the 18 port, PORT_LOG 2026-12-11). Qualcomm uses neither.
	if [[ $modem == ice ]]
	then
		local cb15="$deps_path/15files/$size/files/System/Library/Carrier Bundles/iPhone"
		if [[ -e "$deps_path/15files/$size/.cb1" && -d "$cb15/Default.bundle" ]]
		then
			local icemsg
			icemsg="$(python3 -I "$P/tools/bbspoof/ice_carrier_files.py" "$cb15" "$stage" "$cell_bundles")" || { user_message 'staging the iPhone 7 carrier PRI/GRI files failed'; exit 1 }
			user_message "Intel modem files: $icemsg"
		else
			user_message 'warning: no iOS 15.8.8 carrier files in deps/15files (run a full install once): Intel LTE needs them'
		fi
	fi

	cp "$loc_src" "$stage/$loc_rel.ipad"
	python3 -I "$P/tools/loctable_iphone.py" "$loc_src" "$stage/$loc_rel" > /dev/null || { user_message 'loctable_iphone failed'; exit 1 }
	[[ -s "$stage/$loc_rel" ]] || cp "$loc_src" "$stage/$loc_rel"
}

# install_baseband_links: on the ramdisk, with preboot on /mnt6. Mounts FactoryData (disk0s1s5) on /mnt5 itself.
# iOS 17 knows the iPhone 7's modems only as the iPhone 8 ones (bbspoof's D201/D211/D20/D21 sibling), so like the 16 port:
#   Intel (d101/d111):    Baseband/ICE17 -> ICE16, FDR bbcl/bbpc/bbpv-00000065-* -> -00000060-*
#   Qualcomm (d10/d11):   Baseband/Mav17 -> Mav16, FDR bbcl/bbpc/bbpv-0003B0E1-* -> -009540E1-*  (UNTESTED)
# plus, in usr/local/standalone/firmware/Baseband, a link to every firmware file in the root: 17 has emptied the
# iPhone 8 rows, so the firmware path suffix is "" and BBUpdater looks in the Baseband folder itself. Idempotent.
function install_baseband_links
{
	local src dst oldid newid
	if [[ $modem == ice ]]
	then
		src=ICE16; dst=ICE17; oldid=00000060; newid=00000065
	else
		src=Mav16; dst=Mav17; oldid=009540E1; newid=0003B0E1
	fi
	user_message "linking baseband firmware ($dst -> $src) and FDR files ($newid -> $oldid)"
	ios_ssh_try /sbin/mount_apfs /dev/disk0s1s5 /mnt5 > /dev/null 2>&1 || true
	ios_ssh test -d /mnt5/FactoryData/System/Library/Caches/com.apple.factorydata || { user_message 'FactoryData not found on disk0s1s5'; exit 1 }
	ios_ssh sh -s <<EOF
set -e
B=/mnt6/$preboot_folder/usr/local/standalone/firmware/Baseband
B2=/mnt6/$preboot_folder/usr/standalone/firmware/Baseband
FD=/mnt5/FactoryData/System/Library/Caches/com.apple.factorydata
test -d \$B/$src || { echo "no \$B/$src (wrong modem for this model?)"; exit 1; }
cd \$B
test -e $dst || test -L $dst || ln -s $src $dst
for f in $src/*; do n=\${f#$src/}; test -e "\$n" || test -L "\$n" || ln -s "\$f" "\$n"; done
if test -d \$B2/$src; then cd \$B2; test -e $dst || test -L $dst || ln -s $src $dst; fi
cd \$FD
for k in bbcl bbpc bbpv; do for f in \$k-$oldid-*; do test -e "\$f" || continue; s=\${f#\$k-$oldid-}; test -e "\$k-$newid-\$s" || test -L "\$k-$newid-\$s" || ln -s "\$f" "\$k-$newid-\$s"; done; done
ls -la \$B
ls -la \$FD | grep -E 'bb(cl|pc|pv)-'
EOF
	ios_ssh_try /sbin/umount /mnt5 > /dev/null 2>&1 || true
}

# MARK: boot files (personalized with the onboard IM4M)

function copy_sep
{
	if [[ -n "$SEP_FILE" ]]
	then
		[[ -s "$SEP_FILE" ]] || { user_message "SEP_FILE not found: $SEP_FILE"; exit 1 }
		user_message "using SEP_FILE: ${SEP_FILE:t}"
		cp "$SEP_FILE" sep-firmware.im4p
	elif [[ "$SEP" == stock ]]
	then
		# the stock iPad 7 17.7 sepOS (j171): boots, but the home button and Touch ID don't work with it
		user_message 'SEP=stock: using the stock iPad 7 17.7 sepOS (no home button / Touch ID)'
		cp "$deps_path/sep-firmware.$spoof.im4p" sep-firmware.im4p
	else
		# default since 2026-12-08: the iPad Pro 2 sepOS patched for T8010 (home button confirmed)
		[[ -s "$deps_path/custom_sep.im4p" ]] || { user_message 'deps/custom_sep.im4p not built (tools/build_custom_sep.sh); SEP=stock for the iPad 7 sepOS'; exit 1 }
		user_message 'using the custom (iPad Pro 2, T8010-patched) sepOS (default; SEP=stock for the iPad 7 one)'
		cp "$deps_path/custom_sep.im4p" sep-firmware.im4p
	fi
}

# dt_add17_props <dt.json>: copy the 17-new, non-identity properties from the iPad 7 17.7 tree into the iPhone tree
# (tools/dt_add17.py; e-apfs, app-macho-architecture, partition-style, trm-*, chosen placeholders, machine-timeouts).
# e-apfs is always added: the Data volume is on the 17 Enhanced APFS side (split Data + User, eAPFS system keybag),
# and without it keybagd can't load the bag and reboots (PORT_LOG 2026-12-07).
function dt_add17_props
{
	local donor="$deps_path/DeviceTree.$spoof.im4p"   # iPad 7 17.7 (21H16) DT
	[[ -s "$donor" ]] || { user_message "missing $donor (needed for the 17 DT properties)"; exit 1 }
	img4 -i "$donor" -o dt17.bin > /dev/null 2>&1
	devicetree-parse dt17.bin > dt17.json
	python3 -I "$P/tools/dt_add17.py" "$1" dt17.json dt_patched.json --eapfs || { user_message 'dt_add17 failed'; exit 1 }
	mv dt_patched.json "$1"
}

# build_dt: dt2.bin = the iPhone's own 15.8.8 device tree (no model rename: userspace must see the iPhone identity;
# the j171ap im4m signs the DT bytes, not the model, so the wrap stays valid) plus the 17-new properties.
function build_dt
{
	img4 -i "$deps_path/DeviceTree.$model.im4p" -o dt.bin > /dev/null 2>&1
	[[ -s dt.bin ]] || { user_message 'failed to unpack the device tree'; exit 1 }
	devicetree-parse dt.bin > dt.json
	dt_add17_props dt.json
	devicetree-repack dt.json dt2.bin
	[[ -s dt2.bin ]] || { user_message 'device tree repack failed'; exit 1 }
}

function build_boot_files
{
	user_message 'building boot files'

	# LLB keys for 15.8.8 / 19H422 (from the 16 port's script)
	local llb_key
	case "$llb_family" in
		d10) llb_key='3a8d41070ef7f96788d1d3efa1057ff359bb663cc265853ea5c72dac0f06dc6686640ae93db6d3fc8c48edd42a606ad2' ;;
		d11) llb_key='184847ebde1fe89dc475c4db2e519e929e2e6101a21f275956881df6d056b6b761670b9afb0e4d9c84bf6bcba14d832e' ;;
	esac
	img4 -i "$deps_path/LLB.$llb_family.im4p" -o llb.bin -k "$llb_key" > /dev/null 2>&1
	grep -qa iBoot llb.bin 2> /dev/null || { user_message "failed to decrypt LLB.$llb_family.im4p"; exit 1 }
	iBoot64Patcher llb.bin llb2.bin
	# iBootpatch2 (the 16 script's modded build): local boot, kernelcachd/devicetred/EVA names, and -RF also turns off the
	# system-volume-auth-blob (SSV) check, so the LLB still boots after "remove iOS 15 completely" wipes disk0s1s1
	iBootpatch2 -RF -i llb2.bin -o llb3.bin

	build_dt

	mkdir -p preboot/usr/standalone/firmware/FUD preboot/System/Library/Caches/com.apple.kernelcaches
	local kc_src="${KC_FILE:-$artifacts_path/kernelcache.im4p}"
	[[ -s "$kc_src" ]] || { user_message "missing kernelcache: $kc_src"; exit 1 }
	user_message "using kernelcache: $kc_src"
	img4 -i "$kc_src" -M im4m -o preboot/System/Library/Caches/com.apple.kernelcaches/kernelcachd
	img4 -i dt2.bin -A -T dtre -M im4m -o preboot/usr/standalone/firmware/devicetred.img4
	img4 -i "$deps_path/AVE.im4p" -M im4m -o preboot/usr/standalone/firmware/FUD/EVA.img4
	img4 -i "$deps_path/AOP.im4p" -M im4m -o preboot/usr/standalone/firmware/FUD/AOP.img4
	tar --no-mac-metadata --uid 0 --gid 0 -cf preboot.tar -C preboot .

	# cryptex files for preboot/cryptex1/current (ticket named for the spoofed board)
	mkdir -p cryptex
	cp "$deps_path/17images/"{os.dmg.trustcache,os.dmg.root_hash,app.dmg.trustcache,app.dmg.root_hash} cryptex/
	cp im4m "cryptex/apticket.$spoof.$ecid.im4m"
	# the DT is no longer spoofed: libignition may look the ticket up by the iPhone board name
	local b
	for b in d10ap d101ap d11ap d111ap
	do
		cp im4m "cryptex/apticket.$b.$ecid.im4m"
	done
	tar --no-mac-metadata --uid 0 --gid 0 -cf cryptex.tar -C cryptex .

	# staged here; moved to $persistent_path only once the install is confirmed
	mkdir -p boot_new
	img4 -i llb3.bin -A -T ibss -M im4m -o boot_new/llb.img4
	cp im4m boot_new/im4m
}

# MARK: install

function do_install
{
	user_message 'adding new system volume'

	# A previous failed run may have left a Xystem volume (newfs_apfs -v Xystem then fails with "File exists").
	# Reuse it: a stray is a volume at s7+ NAMED Xystem that holds our root.dmg and has no /System. Only Xystem-named
	# volumes are mounted: after the RD17 split the encrypted System Data volume is s9, and mounting it from this SEP-less
	# ramdisk would hang (as s2 does). If names can't be read, no volume is probed and a new one is made.
	local new_vol= n d
	for n in 7 8 9 10 11 12 13 14 15
	do
		d=disk0s1s$n
		ios_ssh_try test -e /dev/$d || continue
		[[ "$(vol_name $n)" == Xystem ]] || continue
		ios_ssh_try /sbin/mount_apfs -o rw /dev/$d /mnt8 > /dev/null 2>&1 || continue
		if ios_ssh_try test -e /mnt8/root.dmg && ! ios_ssh_try test -e /mnt8/System
		then
			ios_ssh rm -f /mnt8/root.dmg
			ios_ssh /sbin/umount /mnt8
			new_vol=$d
			user_message "reusing the leftover system volume /dev/$d from a previous run"
			break
		fi
		ios_ssh /sbin/umount /mnt8
	done

	if [[ -z "$new_vol" ]]
	then
		local before="$(ios_ssh ls /dev | grep -E '^disk0s1s[0-9]+$' | sort)"
		ios_ssh /sbin/newfs_apfs -A -D -o role=r -v Xystem /dev/disk0s1
		sleep 2
		local after="$(ios_ssh ls /dev | grep -E '^disk0s1s[0-9]+$' | sort)"
		new_vol="$(comm -13 <(echo "$before") <(echo "$after"))"
		if [[ $(echo "$new_vol" | wc -l) -ne 1 || -z "$new_vol" ]]
		then
			user_message "could not identify the new volume (before: $before / after: $after)"
			exit 1
		fi
		user_message "new system volume: /dev/$new_vol"
	fi
	vol_num="${new_vol##*s}"

	ios_ssh /sbin/mount_apfs /dev/$new_vol /mnt8

	user_message 'sending root filesystem (slow)'

	ios_scp_to root.dmg /mnt8/root.dmg       # hard link to deps/17images/root.dmg (build_overlay)
	ios_ssh /sbin/umount /mnt8

	user_message 'inverting system volume'

	ios_ssh /System/Library/Filesystems/apfs.fs/apfs_invert -d /dev/disk0s1 -s $vol_num -n root.dmg

	ios_ssh /sbin/mount_apfs /dev/disk0s1s6 /mnt6
	ios_ssh /sbin/mount_apfs /dev/$new_vol /mnt8

	user_message 'sending cryptexes (slow)'

	ios_ssh mkdir -p /mnt6/cryptex1/current /mnt6/Cryptexes/OS /mnt6/Cryptexes/App
	ios_scp_to "$deps_path/17images/os.dmg" /mnt6/cryptex1/current/os.dmg
	ios_scp_to "$deps_path/17images/app.dmg" /mnt6/cryptex1/current/app.dmg

	user_message 'adding iPhone 7 files and boot files'

	for dir in $replace_dirs
	do
		ios_ssh rm -rf "/mnt8/$dir"
	done

	ios_scp_to overlay.tar /mnt8/overlay.tar
	ios_scp_to preboot.tar /mnt8/preboot.tar
	ios_scp_to cryptex.tar /mnt8/cryptex.tar

	# don't update modification times or existing folders' permissions
	ios_ssh /usr/bin/tar -xf /mnt8/overlay.tar -C /mnt8 -m --no-overwrite-dir
	ios_ssh /usr/bin/tar -xf /mnt8/preboot.tar -C /mnt6/$preboot_folder -m --no-overwrite-dir
	ios_ssh /usr/bin/tar -xf /mnt8/cryptex.tar -C /mnt6/cryptex1/current -m --no-overwrite-dir
	ios_ssh rm /mnt8/overlay.tar /mnt8/preboot.tar /mnt8/cryptex.tar

	# stash staged_system_apps where the data volume won't hide it; rc.d script moves it back at first boot
	ios_ssh mv /mnt8/private/var/staged_system_apps /mnt8/staged_system_apps

	install_baseband_links

	user_message 'pointing palera1n at the new volume'

	ios_ssh /usr/sbin/nvram p1-fakefs-rootdev=disk1s$vol_num


	# as the 16 port: delete iOS 15's kernelcache, so the phone only boots 17 (through this script). The 17 kernel is the
	# separate kernelcachd. -f: a re-install finds it already gone (and removes the kernelcache.bak older installs kept).
	user_message 'disabling iOS 15 (deleting its kernelcache)'

	ios_ssh rm -f /mnt6/$preboot_folder/System/Library/Caches/com.apple.kernelcaches/kernelcache /mnt6/$preboot_folder/System/Library/Caches/com.apple.kernelcaches/kernelcache.bak

	# as the 16 port: optionally wipe iOS 15's system volume (disk0s1s1, ~7 GB). Nothing of this port reads it: the 17
	# system is the fakefs, RD17 keeps its backups there, and the 15 files come from the IPSW. The update install keeps
	# working afterwards (the build check above accepts an empty s1). Data, preboot and activation are not touched.
	if [[ -z "$sys15_removed" ]]
	then
		if user_prompt_yes_no 'remove iOS 15 completely? this reclaims about 7 GB, but any issue with iOS 17 will require a full restore.'
		then
			user_message 'wiping the iOS 15 system volume'
			ios_ssh /sbin/newfs_apfs disk0s1s1
		else
			user_message "iOS 15 is left intact; you may remove it later with this command (in iOS 17, over SSH):"
			user_message '• newfs_apfs disk1s1'
		fi
	fi

	user_message 'unmounting volumes'

	ios_ssh /sbin/umount /mnt6
	ios_ssh /sbin/umount /mnt8

	ios_ssh /sbin/reboot
}

# MARK: boot an installed iPhone

function boot_device
{
	[[ -s "$persistent_path/llb.img4" ]] || { user_message "llb.img4 missing or empty: $persistent_path/llb.img4"; exit 1 }

	while true
	do
		user_dfu_helper

		openra1n "$PWD/Pongo.bin" || true
		sleep 5

		local st="$(irecovery -q 2> /dev/null | tr '\n' ' ')"
		if [[ "$st" != *'MODE: DFU'* ]]
		then
			user_message "something went wrong with pwndfu, please retry (irecovery -q: $st)"
			continue
		fi

		# yolodfu: send unsigned LLB via the active pwn exploit. Keep stderr so we see the irecovery error.
		local yolo_err
		yolo_err="$(irecovery -f "$persistent_path/llb.img4" 2>&1 1>/dev/null)" || true
		sleep 5

		st="$(irecovery -q 2> /dev/null | tr '\n' ' ')"
		if [[ "$st" != *'MODE: DFU'* ]]
		then
			user_message "something went wrong with yolodfu, please retry"
			user_message "  irecovery -q now: ${st:-<no device>}"
			[[ -n "$yolo_err" ]] && user_message "  irecovery -f said: $yolo_err"
			# a mode other than DFU means iBoot got control; reset to get back to DFU for the retry
			irecovery -c reset > /dev/null 2>&1 || true
			sleep 2
			continue
		fi

		break
	done

	palera1n-macos-universal -f -p -k Pongo.bin

	local sep_stage="/send sep_racer
modload
/send sep-firmware.im4p
sep payload
sep sep_flag 0x12
sep pwn
"
	local overlay_stage="
/send binpack.dmg
overlay
"
	[[ -n "$rd_file" ]] && overlay_stage=   # Apple's ramdisk as root (RD17): no palera1n binpack

	pongoterm <<< "$sep_stage
/send checkra1n-kpf-pongo
modload
palera1n_flags $p1_flags

/send ${rd_file:-ramdisk.dmg}
ramdisk
$overlay_stage
xargs $boot_args

xfb
bootx" 2>&1 | while read line
	do
		echo "$line"
		if [[ "$line" == *'[Disconnected]'* ]]
		then
			killall pongoterm
		fi
	done
}

# MARK: main

check_and_get_deps

# SSH_INSTALL=1: ramdisk, (re)install the Wi-Fi SSH that a full install ships (build_overlay): artifacts/sshd.sh as
# rc.d/zz_sshd.sh (binpack dropbear on port 2222, key auth with artifacts/portssh_key), the public key in /portdiag/ssh,
# and /bin/sh -> /cores/binpack/bin/sh (root's shell; iOS 17 has no /bin/sh). SSH_INSTALL=remove undoes all three. Connect with:
#   ssh -i artifacts/portssh_key -p 2222 -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null root@<phone ip>
if [[ -n "$SSH_INSTALL" ]]
then
	user_dfu_helper
	check_model
	boot_ssh_ramdisk

	mount_fakefs
	if [[ "$SSH_INSTALL" == remove ]]
	then
		ios_ssh 'rm -f /mnt8/private/etc/rc.d/zz_sshd.sh; rm -rf /mnt8/portdiag/ssh; test -L /mnt8/bin/sh && rm -f /mnt8/bin/sh'
		user_message 'SSH removed'
	else
		ios_ssh 'mkdir -p /mnt8/portdiag/ssh'
		ios_scp_to "$artifacts_path/portssh_key.pub" /mnt8/portdiag/ssh/authorized_keys
		ios_scp_to "$artifacts_path/sshd.sh" /mnt8/private/etc/rc.d/zz_sshd.sh
		ios_ssh 'chmod 755 /mnt8/private/etc/rc.d/zz_sshd.sh; chmod 644 /mnt8/portdiag/ssh/authorized_keys; test -e /mnt8/bin/sh || ln -s /cores/binpack/bin/sh /mnt8/bin/sh; ls -la /mnt8/bin /mnt8/private/etc/rc.d /mnt8/portdiag/ssh'
		user_message 'SSH installed: after boot, ssh -i artifacts/portssh_key -p 2222 root@<phone ip>'
	fi
	ios_ssh_try /sbin/umount /mnt8 > /dev/null 2>&1 || true
	ios_ssh /sbin/reboot
	exit 0
fi

# CELL_ONLY=1: ramdisk, install just the cellular setup onto an already-installed system (the same pieces a full install
# ships: build_cell_overlay + install_baseband_links). The stock CommCenter / Cellular.loctable are read back from the
# fakefs (.orig / .ipad if a previous run kept them); only the SE 2 carrier bundles come from an IPSW. Re-running is safe.
if [[ -n "$CELL_ONLY" ]]
then
	get_se2_files                    # carrier bundles (downloads before the ramdisk boots)
	user_dfu_helper
	check_model
	boot_ssh_ramdisk
	get_boot_info

	mount_fakefs
	ios_ssh test -e /mnt8/$cc_rel || { user_message "no CommCenter on $fakefs_dev, is that the fakefs?"; exit 1 }

	cc_pull=/mnt8/$cc_rel.orig;  ios_ssh_try test -e $cc_pull  || cc_pull=/mnt8/$cc_rel
	loc_pull=/mnt8/$loc_rel.ipad; ios_ssh_try test -e $loc_pull || loc_pull=/mnt8/$loc_rel
	user_message "reading stock CommCenter (${cc_pull:t}) and Cellular.loctable (${loc_pull:t}) from $fakefs_dev"
	ios_ssh cat $cc_pull > cc_stock
	ios_ssh cat $loc_pull > loc_stock
	# the stock CommCenter still loads liblinkguard; a patched one would mean .orig is missing and we'd re-patch it
	strings cc_stock | grep -q '^/usr/appleinternal/lib/liblinkguard.dylib$' || { user_message 'fakefs CommCenter is not stock and there is no CommCenter.orig'; exit 1 }

	rm -rf cell_stage
	build_cell_overlay "$PWD/cc_stock" "$PWD/loc_stock" "$PWD/cell_stage"
	tar --no-mac-metadata --uid 0 --gid 0 --uname root --gname wheel -cf cell.tar -C cell_stage .
	ios_ssh rm -rf "/mnt8/System/Library/Carrier Bundles/iPhone"
	ios_ssh rm -f /mnt8/System/Library/CountryBundles/iPhone
	ios_scp_to cell.tar /mnt8/cell.tar
	ios_ssh /usr/bin/tar -xf /mnt8/cell.tar -C /mnt8 -m --no-overwrite-dir
	ios_ssh rm /mnt8/cell.tar
	ios_ssh ls -la /mnt8/usr/lib/bbspoof.dylib /mnt8/$cc_rel /mnt8/$cc_rel.orig /mnt8/System/Library/CountryBundles/iPhone "/mnt8/System/Library/Carrier Bundles/iPhone/Default.bundle/carrier.plist"
	ios_ssh_try /sbin/umount /mnt8 > /dev/null 2>&1 || true

	ios_ssh /sbin/mount_apfs /dev/disk0s1s6 /mnt6
	install_baseband_links
	ios_ssh /sbin/umount /mnt6
	user_message 'cellular setup installed. rebooting; re-run the script to boot.'
	ios_ssh /sbin/reboot
	exit 0
fi

# DT_ONLY=1: ramdisk, rebuild just the device tree and overwrite devicetred.img4 in preboot, reboot. About a minute.
if [[ -n "$DT_ONLY" ]]
then
	user_dfu_helper
	check_model
	boot_ssh_ramdisk
	get_boot_info

	user_message 'rebuilding devicetred.img4 only'
	build_dt
	img4 -i dt2.bin -A -T dtre -M im4m -o devicetred.img4

	ios_ssh /sbin/mount_apfs /dev/disk0s1s6 /mnt6
	ios_scp_to devicetred.img4 "/mnt6/$preboot_folder/usr/standalone/firmware/devicetred.img4"
	ios_ssh /sbin/umount /mnt6
	user_message 'devicetred.img4 overwritten in preboot. rebooting; re-run the script to boot.'
	ios_ssh /sbin/reboot
	exit 0
fi

# FW_ONLY=1: ramdisk, re-img4-wrap the coprocessor firmwares with the device's im4m, overwrite them in preboot, reboot.
# Useful after adding or updating a FUD firmware (e.g. AOP) without redoing install.
if [[ -n "$FW_ONLY" ]]
then
	user_dfu_helper
	check_model
	check_and_get_deps                  # idempotent; fetches any missing firmware (e.g. AOP.im4p) once
	boot_ssh_ramdisk
	get_boot_info

	user_message 'rebuilding FUD firmwares (AOP, EVA)'
	[[ -s "$deps_path/AOP.im4p" ]] && img4 -i "$deps_path/AOP.im4p" -M im4m -o AOP.img4
	[[ -s "$deps_path/AVE.im4p" ]] && img4 -i "$deps_path/AVE.im4p" -M im4m -o EVA.img4

	ios_ssh /sbin/mount_apfs /dev/disk0s1s6 /mnt6
	ios_ssh mkdir -p "/mnt6/$preboot_folder/usr/standalone/firmware/FUD"
	[[ -s AOP.img4 ]] && ios_scp_to AOP.img4 "/mnt6/$preboot_folder/usr/standalone/firmware/FUD/AOP.img4"
	[[ -s EVA.img4 ]] && ios_scp_to EVA.img4 "/mnt6/$preboot_folder/usr/standalone/firmware/FUD/EVA.img4"
	ios_ssh /sbin/umount /mnt6
	user_message 'FUD firmwares overwritten in preboot. rebooting; re-run the script to boot.'
	ios_ssh /sbin/reboot
	exit 0
fi

# AUTOBOOT_FIX=1: device in Recovery mode -> setenv auto-boot true, saveenv, reboot. Then boot normally with ./run.tool.
# (user_dfu_helper also does the setenv/saveenv on its own whenever it finds a Recovery-mode device.)
if [[ -n "$AUTOBOOT_FIX" ]]
then
	wait_irecovery || { user_message 'no device found in Recovery/DFU (irecovery -q)'; exit 1; }
	if recovery_autoboot_fix
	then
		irec -c 'reboot' || true
		user_message 'rebooting from recovery. now run ./run.tool (answer y) to boot.'
	else
		user_message "device is not in Recovery mode ($(irecovery -q 2> /dev/null | grep '^MODE:')); nothing to do"
	fi
	exit 0
fi

# NVRAM_RESET=1: ramdisk, clear the device nvram (stale boot state / half-set oblit etc.), then restore the one var
# the fakefs boot needs (p1-fakefs-rootdev). Then reboot. Non-destructive to data.
# NVRAM_RESET=fix: only delete keybagd's fatal note and set auto-boot=true (after a keybagd reboot).
if [[ -n "$NVRAM_RESET" ]]
then
	user_dfu_helper
	check_model
	boot_ssh_ramdisk
	if [[ "$NVRAM_RESET" == fix ]]
	then
		# undo keybagd's fatality(): it writes "keybagd=<reason>" and auto-boot=false before rebooting. With auto-boot
		# false the patched LLB falls into recovery instead of yolo DFU ("something went wrong with yolodfu").
		# Targeted: nothing else is cleared (fm-* Find My vars, p1-fakefs-rootdev stay).
		ios_ssh_try /usr/sbin/nvram -p 2>&1 | grep -E '^(auto-boot|keybagd|boot-command|p1-fakefs-rootdev)' || true
		ios_ssh_try /usr/sbin/nvram -d keybagd || true
		ios_ssh /usr/sbin/nvram auto-boot=true
		ios_ssh_try /usr/sbin/nvram -p 2>&1 | grep -E '^(auto-boot|keybagd|boot-command|p1-fakefs-rootdev)' || true
		user_message 'nvram: keybagd note removed, auto-boot=true. rebooting; re-run the script to boot.'
		ios_ssh /sbin/reboot
		exit 0
	fi
	nvram_rootdev="$(ios_ssh_try /usr/sbin/nvram -p 2>/dev/null | awk '/^p1-fakefs-rootdev/{print $2}')"
	rootdev="$nvram_rootdev"
	user_message "current p1-fakefs-rootdev: ${rootdev:-<unset>}"
	user_message 'clearing nvram'
	ios_ssh /usr/sbin/nvram -c
	if [[ -n "$rootdev" ]]
	then
		user_message "restoring p1-fakefs-rootdev=$rootdev"
		ios_ssh /usr/sbin/nvram p1-fakefs-rootdev=$rootdev
	else
		user_message 'WARNING: p1-fakefs-rootdev was unset; the installed OS may not boot until reinstalled'
	fi
	ios_ssh_try /usr/sbin/nvram -p 2>&1 | head -20 || true
	user_message 'nvram cleared. rebooting; re-run the script to boot.'
	ios_ssh /sbin/reboot
	exit 0
fi

# KC_ONLY=1: ramdisk, re-wrap the kernelcache (KC_FILE or kc_run21f_prox) with the device's im4m, overwrite kernelcachd.
if [[ -n "$KC_ONLY" ]]
then
	kc_src="${KC_FILE:-$artifacts_path/kernelcache.im4p}"
	[[ -s "$kc_src" ]] || { user_message "missing kernelcache: $kc_src"; exit 1 }
	user_dfu_helper
	check_model
	boot_ssh_ramdisk
	get_boot_info

	user_message "rebuilding kernelcachd from $kc_src"
	img4 -i "$kc_src" -M im4m -o kernelcachd
	[[ -s kernelcachd ]] || { user_message 'kernelcache wrap failed'; exit 1 }

	ios_ssh /sbin/mount_apfs /dev/disk0s1s6 /mnt6
	ios_scp_to kernelcachd "/mnt6/$preboot_folder/System/Library/Caches/com.apple.kernelcaches/kernelcachd"
	ios_ssh /sbin/umount /mnt6
	user_message 'kernelcachd overwritten in preboot. rebooting; re-run the script to boot.'
	ios_ssh /sbin/reboot
	exit 0
fi

# run_rd17: boot the installed chain (patched LLB, preboot kernelcachd + devicetred, pongo, sep_racer, KPF) with
# deps/rd17.dmg (get_rd17) as the root ramdisk instead of palera1n's. The payload (tools/rd17/rd17payload.c, built by
# tools/rd17/build_rd17.sh with REAL_SPLIT=1, v21) does what Apple's restored does for an update: gigalocker-init, Data
# mount and crypto hints, activation-file backup to the system volume (/portdiag/rd17-NN), apfs_migrator split, commit.
# Progress and a summary stay on screen; it reboots 30 s after it finishes. It skips everything if a "User" volume
# exists. The stock iPad 7 sepOS is used unless SEP/SEP_FILE says otherwise: the one split so far (run 20) ran on it.
# $persistent_path/needs_rd17 (written by the install when Data isn't split) is removed once the user confirms.
function run_rd17
{
	get_rd17
	user_dfu_helper
	check_model
	persistent_path="${boot_base}_$(get_dfu_ecid)"
	[[ -e "$persistent_path/llb.img4" ]] || { user_message "no boot files found for this iPhone (${persistent_path:t}): install first"; exit 1 }
	cp "$deps_path/rd17.dmg" rd17.dmg
	rd_file=rd17.dmg
	# no -restore: with it the storage never published (RD17 run 9)
	[[ -n "$BOOT_ARGS" ]] || boot_args='-v rd=md0 wdt=-1'
	[[ -n "$SEP" || -n "$SEP_FILE" ]] || SEP=stock
	copy_sep
	user_message 'about to split the data + user volumes. \e[4mif this fails for any reason, retry with RD17=1 ./run.tool\e[24m'
	boot_device
	user_message 'the split ramdisk is running; this takes a few minutes. once it reboots back to recovery, you may re-run the script to boot iOS 17.'
	rm -f "$persistent_path/needs_rd17"
}

# RD17=1: run the Data split on an installed iPhone (see run_rd17).
if [[ -n "$RD17" ]]
then
	user_prompt_yes_no 'boot the split ramdisk now?' || exit 0
	run_rd17
	exit 0
fi

boot_dirs=("$boot_base"_*(N/))
if (( $#boot_dirs )) && user_prompt_yes_no 'boot an already installed iPhone?'
then
	user_dfu_helper
	check_model
	persistent_path="${boot_base}_$(get_dfu_ecid)"

	if [[ ! -e "$persistent_path/llb.img4" ]]
	then
		user_message "no boot files found for this iPhone (${persistent_path:t})"
		exit 1
	fi
	if [[ -e "$persistent_path/needs_rd17" ]]
	then
		user_message "this iPhone's Data volume has not been split for iOS 17 yet (the install found no User volume)."
		user_message 'Booting iOS 17 first converts the keybag and leaves usermanagerd without its User volume.'
		if user_prompt_yes_no 'run the split (RD17) now instead?'
		then
			run_rd17
			exit 0
		fi
		user_prompt_yes_no 'boot iOS 17 anyway (not recommended)?' || exit 0
	fi

	copy_sep
	boot_device

	user_message 'all done!'
	exit 0
fi

user_message 'before proceeding, please make sure that'
user_message '• important data is backed up'
user_message '• the iPhone is on iOS 15.8.8, set up and activated'
user_message '• \e[4mno passcode\e[24m and no Touch ID are set'

user_dfu_helper
check_model                              # $model, $size, $model_dir, $llb_family
check_install_deps                       # downloads before the ramdisk boots (needs $size)
boot_ssh_ramdisk
get_boot_info
build_overlay
build_boot_files

if ! user_prompt_yes_no 'ready to install. really do it?'
then
	user_message 'the iPhone has not been modified'
	ios_ssh /sbin/reboot
	exit 0
fi

rm -rf "$persistent_path"
mv boot_new "$persistent_path"

do_install

if [[ $data_split == yes ]]
then
	user_message 'all done! Data was already split for iOS 17. Run the script again (answer y) to boot iOS 17.'
	exit 0
fi
touch "$persistent_path/needs_rd17"
user_prompt_enter 'iOS 17 expects data + user volumes to be split, enter to boot a ramdisk that does this'
run_rd17
