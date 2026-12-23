#!/usr/bin/env python3
"""Decide, by rule, which of the enumerated articles are worth a reader's look.

The feed's quality bar asks for practice-informing trials, guidelines, consensus statements, registries, safety
notices and debate-settling meta-analyses. Nearly everything else that journals register (letters, editorials,
case reports, laboratory work, small observational series) can be told apart by its title and abstract, so the
scheduled runs need not read it. `judge` gives the reason an article was kept or left out. It leans towards
keeping: tools/test_feed_tools.py holds it to the papers the feed has already posted.

Used by tools/enumerate.py (it marks each item) and tools/feed.py (it prints the kept ones). Standard library only.
"""
import re

I = re.I

# Journals whose every trial or guideline concerns the feed's readers; the others also need a word from TOPIC.
OWN_GROUPS = {"Core anesthesiology", "More anesthesiology", "Cardiothoracic", "MCS, heart failure, transplant", "Critical care"}
OWN_JOURNALS = {"Regional Anesthesia & Pain Medicine", "Int J Obstetric Anesthesia", "Pediatric Anesthesia",
                "Pediatric Critical Care Medicine", "J Am Soc Echocardiogr", "Liver Transplantation", "J Trauma Acute Care Surg"}

GUIDANCE = re.compile(r"\b(guidelines?|consensus|practice (advisory|parameters?|guidance|alert)|scientific statement|position (statement|paper)|"
                      r"expert (panel|opinion|statement)|recommendations?|standards? (of|for)|task force|joint statement|"
                      r"best practices?|advisory|appropriate use criteria|policy statement|universal definition|definitions?)\b", I)
TRIAL_TITLE = re.compile(r"\b(randomi[sz]ed|randomi[sz]ation|trials?|non-?inferiority|placebo|double-blind|cluster|crossover|platform)\b", I)
VERSUS_TITLE = re.compile(r"\b(versus|vs\.?|compared (with|to))\b", I)
TRIAL_TEXT = re.compile(r"\b(randomly (assigned|allocated)|were randomi[sz]ed|randomi[sz]ed (controlled|clinical|trial|\d)|"
                        r"(trial|open-label|multicent(er|re)|cluster|platform)[^.]{0,60}randomi[sz]ed|assigned[^.]{0,60}in a \d:\d ratio)", I)
SYNTHESIS = re.compile(r"\b(meta-?analys[ie]s|systematic review)\b", I)
REGISTRY = re.compile(r"\b(registry|registries|annual report|nationwide|national|population-based|multicent(er|re)|multi-?institutional|international|"
                      r"cohort|database|propensity|target trial|emulat\w+|trends?|outcomes?|prospective|survival|mortality|validation)\b", I)
SAFETY = re.compile(r"\b(recalls?|safety (communication|alert|notice)|FDA|approv(al|ed)|black box|boxed warning|withdrawn from)\b")

# "Fluids in Septic Shock (FISSH)": a named study, whatever else its title says.
ACRONYM = re.compile(r"\((?:the )?[A-Z][A-Za-z]*[A-Z0-9][A-Za-z0-9 -]{1,20}\)|^[A-Z][A-Z0-9-]{3,}\b[ :]")

TOPIC = re.compile(
    r"an(a)?esth|sedat|analges|opioid|perioperat|intraoperat|preoperat|postoperat|surg|operati(ve|on)|nerve block|neuraxial|epidural|spinal|"
    r"intubat|airway|laryngoscop|ventilat|oxygen|extubat|neuromuscular|sugammadex|"
    r"cardiopulmonary bypass|cardiac arrest|cardiogenic|shock|sepsis|septic|vasopress|norepinephrine|critical(ly)? ill|intensive care|resuscitat|"
    r"extracorporeal|\bECMO\b|\bECPR\b|ventricular assist|\bLVAD|impella|mechanical (circulatory )?support|unloading|"
    r"transplant|bypass|valve|aort(a|ic)|mitral|tricuspid|\bTAVR|\bTAVI|\bTEER|endovascular|aneurysm|"
    r"echocardio|\bTEE\b|transesophageal|diastolic|haemodynam|hemodynam|"
    r"transfus|bleed|h(a)?emorrhag|tranexamic|fibrinogen|platelet|anticoag|antiplatelet|heparin|protamine|warfarin|plasma|whole blood|"
    r"cesarean|caesarean|preeclampsia|labou?r|postpartum|placenta|obstetric|"
    r"trauma|injur|burn|kidney injury|deliri|fluid|crystalloid|albumin|saline|"
    r"cardiac|coronary|\bheart|liver|gastric|fasting|myocardial infarction|heart failure|cardiomyopath|congenital heart|pulmonary (hypertension|embol)|stroke|thromb|"
    r"GLP-1|SGLT2|glucose|hypertherm|hypotherm|temperature|cirrho|hepat|lung (resection|cancer surg)|thoracoscop|thoracic|ARDS|respiratory (failure|distress|support)|"
    r"dexmedetomidine|ketamine|propofol|lidocaine|steroid|dexamethasone|hydrocortisone|influenza|pneumonia|physician|burnout|workforce", I)

REJECT_TITLE = re.compile(
    r"\b(protocols?|study design|rationale and design|design and rationale|statistical analysis plan|pilot|feasibility|case (reports?|series|conference|\d)|a case of|"
    r"mice|mouse|murine|rats?|porcine|swine|ovine|canine|rabbits?|zebrafish|in vitro|ex vivo|cadaver\w*|simulation|mannequin|manikin|"
    r"narrative review|scoping review|state-of-the-art|primer|podcast|obituar\w+|in memoriam|book review|quiz|image[s]? in|editorial|commentary|"
    r"letters?|viewpoint|perspectives?|correspondence|author response|infographics?|visual abstract|journal club|poem|"
    r"preclinical|knowledge, attitudes|bibliometric|mendelian randomi[sz]ation)\b", I)

# Letters about another paper, also when that paper is a guideline.
REPLY = re.compile(r"\b(comment on|response to|reply to|letters?|regarding article)\b|[—-]\s?reply\b", I)

# General journals whose short titles name no design ("Tricuspid-Valve Intervention in Heart Failure"): on topic is enough.
MAJOR = {"NEJM", "JAMA", "Lancet", "New England Journal of Medicine", "The Lancet"}

QUESTION = re.compile(r"\?\s*$")


def judge(item):
    """(keep, reason, score) for one enumerated article: title, abstract, journal, group, noise, bulk."""
    title, abstract = item.get("title") or "", item.get("abstract") or ""
    if item.get("noise") or not title:
        return False, "noise", 0
    guidance = bool(GUIDANCE.search(title))
    trial = bool(TRIAL_TITLE.search(title) or TRIAL_TEXT.search(abstract))
    if item.get("bulk") and not guidance:
        return False, "meeting abstracts registered together", 0
    if REPLY.search(title) or (REJECT_TITLE.search(title) and not guidance):
        return False, "title: " + (REPLY.search(title) or REJECT_TITLE.search(title)).group(0).lower(), 0
    own = item.get("group") in OWN_GROUPS or item.get("journal") in OWN_JOURNALS
    if not own and not TOPIC.search(title) and len(TOPIC.findall(abstract)) < 2:
        return False, "topic", 0
    acronym = bool(ACRONYM.search(title))
    if guidance:
        return True, "guidance", 5
    if trial:
        return True, "trial", 5 if TRIAL_TITLE.search(title) else 4
    if SAFETY.search(title):
        return True, "safety or regulatory", 4
    if SYNTHESIS.search(title):
        return True, "synthesis", 3
    if REGISTRY.search(title) or (acronym and abstract):
        return True, "registry or cohort", 2
    if VERSUS_TITLE.search(title) and not QUESTION.search(title):
        return True, "comparison", 2
    if item.get("journal") in MAJOR and TOPIC.search(title) and not QUESTION.search(title):
        return True, "major journal, on topic", 3 if abstract else 1
    return False, "no design word in the title or abstract", 0
