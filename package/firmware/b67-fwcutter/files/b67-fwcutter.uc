#!/usr/bin/ucode
/*
 * SPDX-License-Identifier: GPL-2.0-only
 *
 * b67-fwcutter: takes the microcode for the b67 driver (the 2.4 GHz radio inside
 * the BCM6750) out of the wl driver in the vendor's system of this router.
 *
 *	b67-fwcutter WL.KO OUTDIR
 *
 * It reads the file by the names of its symbols and only accepts release
 * 17.10.157: each file must have the checksum of the ones that b67 is known to
 * work with. The files are Broadcom's. They stay on the router.
 */
'use strict';

import { open, mkdir, writefile } from 'fs';
import { unpack, pack } from 'struct';
import { sha256 } from 'digest';

/*
 * The symbol, bytes in a word (0: a list of register writes) and the checksum. The
 * files with _1 are for the minor revision 1 of the 802.11 core.
 */
const files = {
	"d11ucode_mu130": [ "ucode_mu130.fw", 4,
		"4db5f4ead12a6f21a2a392301960496e0ff6ba5a13c068f3469511604a5356fb" ],
	"d11ucodex_mu130": [ "ucodex_mu130.fw", 4,
		"3675b535900fe75d217eb05f30816abd42111451e8dd6c6e4f120e68cd6987b1" ],
	"vasip_11ax_2x2_pmw": [ "vasip_11ax_2x2_pmw.fw", 4,
		"188f76bf5ffa0a17a64a37b9155dd5bf935af6b157bf0531a276f2946a9775fb" ],
	"vasip_11ax_2x2_dmw": [ "vasip_11ax_2x2_dmw.fw", 4,
		"50f083c70adc85191e4030cb64989377bbfe7d9276a40a6e1d8145846029e26d" ],
	"d11smc1": [ "smc1.fw", 2,
		"9ed86892e4136cab61e60ca74908e4a9945993d6558a88b0a1f892c23bc63a07" ],
	"d11ax51initvals130": [ "ax51initvals130.fw", 0,
		"4a8b4075f7575890331a10c5ffce446bb4753f394fe41d291a10a8f51a4b3fb9" ],
	"d11ax51initvalsx130": [ "ax51initvalsx130.fw", 0,
		"83d4419d8a68ae17180ba5a6be6309411c45831e608445cbc41e43b64ffc485b" ],
	"d11ax51bsinitvals130": [ "ax51bsinitvals130.fw", 0,
		"e61a0a3c3c87a5db15dc01b1228b92d75b1395dd68a76a7bd967d920457c9851" ],
	"d11ucode_mu130_1": [ "ucode_mu130_1.fw", 4,
		"558ad06bdf89f066d8cd1db33bdf2f2e2ccaede454b2f701c6e5cf1e1f7659f8" ],
	"d11ucodex_mu130_1": [ "ucodex_mu130_1.fw", 4,
		"3675b535900fe75d217eb05f30816abd42111451e8dd6c6e4f120e68cd6987b1" ],
	"d11ax51initvals130_1": [ "ax51initvals130_1.fw", 0,
		"8a519644c04cfb4d4b1e5a6aa5606d567e711c508578e4883692dd2aa60757da" ],
	"d11ax51initvalsx130_1": [ "ax51initvalsx130_1.fw", 0,
		"8939e7422c3ea46fe2342570dbf304925ba6c1598a7c3a677665da71bda0f303" ],
	"d11ax51bsinitvals130_1": [ "ax51bsinitvals130_1.fw", 0,
		"e61a0a3c3c87a5db15dc01b1228b92d75b1395dd68a76a7bd967d920457c9851" ],
};

function fail(text) {
	warn("b67-fwcutter: " + text + "\n");
	exit(1);
}

function read_at(f, at, len) {
	f.seek(at);
	const data = f.read(len);
	if (length(data) != len)
		fail("the file ends too early");
	return data;
}

const f = open(ARGV[0] ?? "", "r");
if (!f || !ARGV[1])
	fail("usage: b67-fwcutter WL.KO OUTDIR");

const head = read_at(f, 0, 52);
if (substr(head, 0, 6) != "\x7fELF\x01\x01")
	fail("not a 32-bit little-endian ELF file");
const shoff = unpack("<I", head, 0x20)[0];
const shnum = unpack("<H", head, 0x30)[0];
const shdr = read_at(f, shoff, 40 * shnum);
let sections = [];
for (let i = 0; i < shnum; i++)
	push(sections, unpack("<10I", shdr, 40 * i));

/* Name -> file offset and size of the data that is asked for */
let found = {};
for (let sec in sections) {
	if (sec[1] != 2)	/* SHT_SYMTAB */
		continue;
	const names = read_at(f, sections[sec[6]][4], sections[sec[6]][5]);
	const syms = read_at(f, sec[4], sec[5]);
	for (let at = 0; at < sec[5]; at += 16) {
		const s = unpack("<IIIBBH", syms, at);
		if ((s[3] & 15) != 1 || !s[2] || !s[5] || s[5] >= shnum)
			continue;	/* STT_OBJECT with data only */
		const c = ord(names, s[0]);
		if (c != 100 && c != 117 && c != 118 && c != 115)	/* d u v s */
			continue;
		const part = substr(names, s[0], 40);
		const name = substr(part, 0, index(part, "\x00"));
		if (files[name] && !found[name])
			found[name] = [ sections[s[5]][4] + s[1], s[2] ];
	}
}

/* 'u': the words turned to big-endian, the size is in bytes */
function ucode(data, unit) {
	const n = length(data) / unit, step = 64;
	let out = [ pack(">cBxxI", "u", 1, length(data)) ];
	for (let i = 0; i < n; i += step) {
		const k = min(step, n - i), t = (unit == 4) ? "I" : "H";
		push(out, pack(`>${k}${t}`, ...unpack(`<${k}${t}`, data, i * unit)));
	}
	return join("", out);
}

/* 'i': register writes, the size is their number */
function initvals(data, name) {
	let out = [];
	for (let at = 0; at + 8 <= length(data); at += 8) {
		const r = unpack("<HHI", data, at);
		if (r[0] == 0xffff)
			return pack(">cBxxI", "i", 1, length(out)) + join("", out);
		if (r[0] >= 0x1000 || (r[1] != 2 && r[1] != 4) || r[0] % r[1] ||
		    (r[1] == 2 && r[2] > 0xffff))
			break;
		push(out, r[1] == 4 ? pack(">HI", r[0] | 0x8000, r[2]) : pack(">HH", r[0], r[2]));
	}
	fail(name + ": not a list that b67 knows");
}

let done = {};
for (let name, how in files) {
	if (!found[name])
		fail(name + ": not in this driver");
	const data = read_at(f, ...found[name]);
	const out = how[1] ? ucode(data, how[1]) : initvals(data, name);
	if (sha256(out) != how[2])
		fail(name + ": another release than 17.10.157, b67 can't use it");
	done[how[0]] = out;
}
mkdir(ARGV[1]);
for (let name, data in done)
	if (writefile(`${ARGV[1]}/${name}`, data) != length(data))
		fail("can't write " + name);
printf("%d files\n", length(done));
