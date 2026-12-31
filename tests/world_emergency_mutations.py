#!/usr/bin/env python3
"""Proves that the specs of the emergency package notice mistakes: plants one defect at a time in a scratch copy and
expects the named test to fail. Takes some minutes, so tools/check.sh does not run it.
Usage: world_emergency_mutations.py [number ...]"""
import os, pathlib, shutil, subprocess, sys, tempfile
from concurrent.futures import ThreadPoolExecutor

ROOT = pathlib.Path(__file__).resolve().parent.parent
LUAU = ROOT / ".tools/bin/luau"
PARTS, LAW, CHASE = "world_emergency.spec.luau", "world_emergency_law.spec.luau", "world_emergency_pursuit.spec.luau"

# what, file, old text, new text, spec, start of the name of a test that has to fail
PLANTED = [
    ("the unit sees through walls", "Perception.luau", "return if Sightlines.clear(self.lines, eye.position + up, position + vector.create(0, TARGET, 0))",
     "return if true", PARTS, "a unit sees ahead"),
    ("an unseen car is reported all the same", "Perception.luau", "if best ~= 0 then", "if best ~= 0 or contact.track > 0 then", CHASE,
     "2. a wrong true position"),
    ("silent tip: units learn the place of a car near them that nobody sees", "Perception.luau", "if best ~= 0 then",
     "if best ~= 0 or (eyes[1] and vector.magnitude(eyes[1].position - position) < 250) then", CHASE, "1. a car behind"),
    ("a witness names the car's place and calls at once", "Perception.luau", "at = time + self._rng:range(CALL_MIN, CALL_MAX)", "at = time", PARTS,
     "a witness calls"),
    ("units appear in view", "Perception.luau", "distance < NEVER_NEAR", "false and distance < NEVER_NEAR", CHASE, "3. units enter"),
    ("units appear on open sight lines", "Perception.luau", "(distance < ALWAYS_FAR and", "(distance < 0 and", CHASE, "3. units enter"),
    ("a call keeps the search alive", "Knowledge.luau", "seenAt = if last then last.seenAt else report.observedAt", "seenAt = report.observedAt",
     CHASE, "4b. without sight"),
    ("the search never ends", "Cases.luau", "if unseen >= Search.TIME[Cases.force(case)] then", "if unseen >= 1e6 then", CHASE, "4b. without sight"),
    ("the way leads through the car ahead", "Dispatcher.luau", "if ahead and ahead < meters then", "if false then", CHASE, "H2, M8"),
    ("a post drives past him", "Dispatcher.luau", "and fleeing and free(unit) then", "and fleeing then", CHASE, "H2: only a unit"),
    ("a parked car blocks the unit for good", "Dispatcher.luau", "behind.passing = free", "behind.passing = false", CHASE, "H2, M8"),
    ("another plate does not clear a car", "Cases.luau", "if look.plate == wanted.record.description.plate then", "if true then", CHASE, "a car that looks like"),
    ("whoever looks like him pays", "Cases.luau", "if nothing then \"released\" elseif", "if", CHASE, "a car that looks like"),
    ("H1: back after a corner a second case is opened", "Cases.luau", "not (case.track and inView[case.track])", "not case.track", LAW, "H1"),
    ("H3: a case adopts any plate from a photo", "Knowledge.luau", "if last then last.description else table.clone(report.description)", "table.clone(report.description)", LAW, "H3"),
    ("H3: a car in doubt becomes the wanted one", "Cases.luau", "drop(case, false)\n\t\tlose(case)", "case.wanted = nil\n\t\tlose(case)", LAW, "H3"),
    ("H4: recorded never dismissed", "Cases.luau", "if rests then time + Config.PAUSE_DANGEROUS", "if rests and outcome ~= \"recorded\" then time + Config.PAUSE_DANGEROUS", LAW, "H4"),
    ("pursuit in view never broken off", "Cases.luau", "if case.chased > Config.CHASE[Cases.force(case)] then", "if false then", LAW, "H4"),
    ("H5: calls about paid drives count", "Cases.luau", "and not settled(self, report.description", "and true or settled(self, report.description", LAW, "H5"),
    ("remembered plate forgotten", "EmergencyConfig.luau", "MEMORY = 240", "MEMORY = 0", LAW, "a plate that got away"),
    ("M1: nobody near, no end", "Cases.luau", "if case.waited > Config.NOTICE then", "if false then", LAW, "M1"),
    ("M1: no longest time", "Cases.luau", "elseif case.age > Config.LONGEST then", "elseif false then", LAW, "M1"),
    ("M2: a plate is forgotten at once", "Offences.luau", "seen.description.plate or watch.plate", "seen.description.plate", LAW, "M2"),
    ("rail barrier ignored", "Offences.luau", 'or Signals.barrier(program, way.node, since) == "closed"', "", PARTS, "red light"),
    ("M3: struck cars are blamed", "Offences.luau", "watch.excusedUntil = seen.time + Config.STRUCK_TIME", "watch.excusedUntil = 0", LAW, "M3"),
    ("M4: walls count", "Perception.luau", 'contact.with == "vehicle" or', 'contact.with == "object" or contact.with == "vehicle" or', LAW, "M4"),
    ("M4: the struck one is the culprit", "Perception.luau", "if other >= own then", "if other < own then", LAW, "M4"),
    ("M4: braking in front of a player is a weapon", "Perception.luau", 'contact.with == "vehicle" or', 'contact.with == "player" or contact.with == "vehicle" or', LAW, "M4"),
    ("M5: a reset is a free escape", "Cases.luau", 'elseif not forced or (case.fled and evasion == "wish") then "abandoned"', 'elseif not forced then "released"', LAW, "M5"),
    ("M5: a reset keeps the track", "Perception.luau", "self._known[player] = nil", "", LAW, "M5"),
    ("M5: a leap keeps the track", "Perception.luau", "if contact.track ~= 0 and gap <= HANDOVER and leap >", "if false and leap >", LAW, "M5: a leap"),
    ("N1: a leaver in doubt pays the small account", "Cases.luau", "if isWanted and isSeen then", "if false then", LAW, "N1"),
    ("N1: the wanted one leaves unnoticed", "Cases.luau", "or (case.wanted and case.wanted.tracks[track])", "", LAW, "N1"),
    ("N1: old numbers are forgotten", "Perception.luau", "local TRACKS = Config.LONGEST // HANDOVER + 40", "local TRACKS = 12", LAW, "M5: a reset"),
    ("N2: a stop in doubt ends the search", "Cases.luau", "close(self, split(self, case), outcome, time, true)", "close(self, case, outcome, time)", LAW, "N2"),
    ("N2: his lookalike pays at the longest time", "Cases.luau", "lose(case) -- the car in view", "-- the car in view", LAW, "N2"),
    ("N2: the unit stays too far to read", "Dispatcher.luau", "READ_GAP = 7", "READ_GAP = 14", CHASE, "N2"),
    ("N2: no lamps", "Perception.luau", "PLATE_LEAST = 9", "PLATE_LEAST = 0", CHASE, "N2"),
    ("N3: paid once, free for five minutes", "EmergencyConfig.luau", "PAUSE_DANGEROUS = 45", "PAUSE_DANGEROUS = 300", LAW, "N3"),
    ("N3: a departure buys a pause", "Cases.luau", "outcome, time, false, due)", "outcome, time)", LAW, "N3"),
    ("a clock set back leaves him alone", "Cases.luau", "if time < self._time then", "if false then", LAW, "a clock"),
    ("steps without time pile up", "Dispatcher.luau", "newest and observations.time <= newest.time", "false", CHASE, "a step at the same time"),
    ("M6: racers stay wanted", "Cases.luau", "if seen.permit then\n\t\tif case then", "if false then\n\t\tif case then", LAW, "M6"),
    ("stop on the rails", "Streets.luau", "return false\n\t\t\tend\n\t\tend\n\tend\n\treturn true", "return true\n\t\t\tend\n\t\tend\n\tend\n\treturn true", LAW, "nobody is asked"),
    ("fleeing is free", "EmergencyConfig.luau", "ESCAPED_KNOWN = { share = 0.015", "ESCAPED_KNOWN = { share = 0.0", LAW, "whoever is known"),
    ("M9: strip across the oncoming lane", "Roadblock.luau", "math.min(left + across, -class.median / 2)", "half - 3.4", PARTS, "roadblocks: a paved gap"),
    ("no time to react", "EmergencyConfig.luau", "REACTION = 0.6", "REACTION = 0", CHASE, "a unit reacts"),
    ("too strict for a racing game", "EmergencyConfig.luau", "SPEEDING = { factor = 1.35, extra = 3 }", "SPEEDING = { factor = 1.1, extra = 1 }", CHASE, "balance"),
    ("low levels first", "Dispatcher.luau", "if x ~= y then x > y else", "if x ~= y then x < y else", CHASE, "units are shared"),
    ("a second unit before a first for others", "Dispatcher.luau", "for round = 1, #EmergencyConfig.TEAM do\n\t\tfor _, case in order do\n", "for _, case in order do\n\t\tfor round = 1, #EmergencyConfig.TEAM do\n", CHASE, "units are shared"),
    ("units enter beside the last place", "Dispatcher.luau", "away < ENTER_AWAY", "false", CHASE, "a unit called to a case"),
    ("the tire strip lies in the gap", "Roadblock.luau", "strip = { from = left, to = math.min(left + across, -class.median / 2) }", "strip = { from = left, to = half }", PARTS, "roadblocks: a paved gap"),
    ("a roadblock may come too late", "Dispatcher.luau", "(not block.ready and arrival - time < Roadblock.NOTICE)", "false", CHASE, "a roadblock that would"),
    ("the fine is no share", "Consequences.luau", "math.min(money * rate.share, rate.cap)", "rate.cap", PARTS, "consequences"),
    ("one glance is a measurement", "EmergencyConfig.luau", "SPEEDING_TIME = 1.5", "SPEEDING_TIME = 0", PARTS, "offences are measured"),
    ("bystanders do not matter", "Dispatcher.luau", "local care = time < case.careUntil", "local care = false", CHASE, "bystanders at risk"),
    ("more units than the limit", "Dispatcher.luau", "for id = 1, config.limit or 6 do", "for id = 1, 9 do", CHASE, "twelve players"),
    ("a decision without its source", "Knowledge.luau", 'evidence = { source = report.source, observedAt = report.observedAt }',
     'evidence = { source = report.source, observedAt = 0 }', CHASE, "every decision about"),
]


def attempt(item):
    number, (what, file, old, new, spec, test) = item
    with tempfile.TemporaryDirectory() as folder:
        copy = pathlib.Path(folder)
        shutil.copytree(ROOT / "src", copy / "src", ignore=shutil.ignore_patterns("meshes"))
        shutil.copytree(ROOT / "tests", copy / "tests", ignore=shutil.ignore_patterns("headless"))
        path = copy / "src/world/emergency" / file
        source = path.read_text()
        if old not in source:
            return number, what, False, "STALE: the text to change is gone"
        path.write_text(source.replace(old, new, 1))
        try:
            out = subprocess.run([LUAU, "-O2", "--codegen", f"tests/{spec}"], cwd=copy, capture_output=True, text=True, timeout=300)
        except subprocess.TimeoutExpired:
            return number, what, False, "timeout"
        failed = [l.strip()[4:].strip() for l in out.stdout.splitlines() if l.startswith("  FAIL")]
        return number, what, (any(f.startswith(test) for f in failed) if test else len(failed) > 0), "; ".join(f[:60] for f in failed) or "nothing noticed"


wanted = {int(a) for a in sys.argv[1:]}
items = [i for i in enumerate(PLANTED, 1) if not wanted or i[0] in wanted]
missed = 0
with ThreadPoolExecutor(max_workers=int(os.environ.get("JOBS", 2))) as pool:
    for number, what, good, detail in pool.map(attempt, items):
        missed += not good
        print(f"{'caught' if good else 'MISSED'} {number:2} {what}: {detail}", flush=True)
print(f"RESULT mutations: {missed} of {len(items)} not caught (NOT RUN IN STUDIO)")
sys.exit(missed > 0)
