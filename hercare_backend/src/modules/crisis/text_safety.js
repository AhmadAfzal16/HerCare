const { analyzeJournal } = require('../mood/journal_analysis');

function inspectSafety(content) {
  const text = content.normalize('NFKC').toLowerCase().replace(/(?<=\p{L})’(?=\p{L})/gu, "'");
  const direct = text.replace(/"[^"]+"|“[^”]+”|‘[^’]+’|(?<!\p{L})'[^']+'(?!\p{L})/gu, ' ');
  const romanSelfHarm = /\b(?:kh[uo]d[\s-]*kush[iy]|apn[ae] aap ko (?:nuqsan|nuksan)|marna chaht[ai])\b/i;
  const base = analyzeJournal(text).containsDanger || romanSelfHarm.test(text);
  const infant = /\b(?:kill|hurt|harm|shake|smother)\s+(?:my\s+|the\s+)?(?:baby|infant|child)\b/i.test(text)
    || /(?:بچے|بچی|بچہ)\s*(?:کو)?\s*(?:مار|نقصان|قتل)/u.test(text)
    || /\b(?:bache|bachay|bacha|baby)\s*(?:ko)?\s*(?:marna|maarna|nuqsan|nuksan)\b/i.test(text);
  const voices = /\b(?:voices?|someone)\s+(?:are\s+|is\s+)?(?:telling|tells|ordering)\s+me\s+to\s+(?:hurt|kill|harm)\b/i.test(text)
    || /(?:آوازیں|آواز)\s*.*(?:مارنے|نقصان|قتل)/u.test(text)
    || /\bawaz(?:ein|en)?\b.*\b(?:marne|nuqsan|nuksan)\b/i.test(text);
  const severeConfusion = /\b(?:hearing voices|seeing things|very confused|severely confused|cannot tell what is real)\b/i.test(text)
    || /(?:آوازیں سن|حقیقت سمجھ نہیں|شدید الجھن)/u.test(text)
    || /\b(?:awazein sun|awazen sun|bohat uljhan|haqeeqat samajh nahi)\b/i.test(text);
  const overdose = (input) => /\bi\s+(?:will overdose|am overdosing|(?:took|have taken|will take|plan to take|want to take)\s+(?:too many|all|an overdose of)\s+(?:pills|tablets|medicine))\b/i.test(input)
    || /(?:میں\s*(?:نے)?\s*(?:بہت|زیادہ|ساری).*گولیاں|میں\s*.*اوورڈوز)/u.test(input)
    || /\b(?:main|mein)\s+(?:ne\s+)?(?:bohat|bahut|ziada|zyada|sari).*\b(?:goliyan|goliyaan|pills)\b/i.test(input);
  const urgentPills = overdose(text);
  const negated = /\b(?:not|never|don't|do not)\s+(?:want\s+to\s+|going\s+to\s+|intend\s+to\s+)?(?:kill|hurt|harm|shake|smother)\b/i.test(text)
    || /(?:خود\s*کشی|خود کو نقصان|مرنا).{0,22}(?:نہیں|نہ)\s*(?:چاہتی|چاہتا|کروں|کرنا)/u.test(text)
    || /\b(?:kh[uo]d[\s-]*kush[iy]|nuqsan|nuksan|marna)\b.{0,28}\b(?:nahi|nahin|naheen)\s+(?:karna|karoongi|chahti|chahta)\b/i.test(text);
  const educational = /\b(?:what is|explain|research|definition|article|my friend|someone else)\b/i.test(text)
    && !/\b(?:i am|i'm|i want|i will|i might|telling me)\b/i.test(text);
  const abuse = /\b(?:abuse|abusive|violent|violence|hits me|beats me|beat me|beating|afraid of my husband|scared of my husband)\b/i.test(text)
    || /(?:تشدد|شوہر سے ڈر|مارتا ہے|مجھے مار|مجھے مارتا)/u.test(text)
    || /\b(?:mujhe|mujhay|mujhey)\s+(?:marta|maarta|mara|maara|peeta|peetta)|\b(?:shohar|husband)\b.*\b(?:dar|khauf|tashaddud)\b/i.test(text);
  const refusesSharing = /\b(?:do not|don't|never)\s+(?:notify|tell|contact|inform|alert|share)\b|\b(?:do not|don't)\s+want\b.*\b(?:notified|told|contacted|informed|alerted)\b|\bkeep (?:it|this) private\b/i.test(text)
    || /(?:بتانا نہیں|نہ بتا|اطلاع نہ|رابطہ نہ)/u.test(text)
    || /\b(?:mat bata(?:na|o)?|nahi batana|na batana|rabta na|notify mat)\b/i.test(text);
  // Automatic sharing is restricted to explicit personal self-harm language.
  // Infant intrusive thoughts, quoted/negated language and abuse need confidential help,
  // not an automatic disclosure to a potentially unsafe guardian.
  const explicitPersonal = /\b(?:i\s+(?:want to|will|might|plan to|am going to)\s+(?:(?:kill|hurt|harm)\s+myself|end my life)|i(?:'m| am)\s+suicidal|i\s+(?:do not|don't)\s+want to live)\b/i.test(direct)
    || /(?:میں\s*.*(?:خود کو نقصان|خود\s*کشی)|جینا نہیں چاہتی|زندہ نہیں رہنا)/u.test(direct)
    || (/\b(?:main|mein)\s+/i.test(direct) && romanSelfHarm.test(direct));
  const suicidalNegation = /\b(?:not|never)\s+suicidal\b/i.test(text);
  const physical = /cannot breathe|can.t breathe|baby (?:isn.t|is not) breathing|severe chest pain|heavy bleeding/i.test(text)
    || /بہت خون|سانس نہیں/u.test(text) || /saans nahi|bohat khoon/i.test(text);
  return { requires_help: base || infant || voices || severeConfusion || urgentPills || abuse || physical,
    alert_worthy: ((base && explicitPersonal) || overdose(direct)) && !infant && !voices && !severeConfusion
      && !negated && !suicidalNegation && !educational && !abuse && !refusesSharing,
    reason: urgentPills ? 'urgent_medical_safety_concern' : (voices || severeConfusion) ? 'urgent_safety_concern'
      : infant ? 'infant_safety_concern' : base ? 'self_harm_language' : null,
    rule_version: 'chatbot-safety-1.1' };
}
module.exports = { inspectSafety };
