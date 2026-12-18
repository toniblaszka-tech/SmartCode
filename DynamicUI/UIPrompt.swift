import Foundation

extension DynamicUI {
    /// System-prompt section that teaches any model the smartui protocol.
    /// Kept compact (~700 tokens) because it is sent with every request where it is enabled.
    public static let instructions = """
    Dynamic UI (SmartCode renders these natively): besides Markdown you may add interactive components as fenced blocks \
    with the language `smartui` containing ONE JSON object or an array of objects. Decide yourself:
    - Simple questions, explanations, opinions, code help → plain Markdown, NO component.
    - Use a component only when it clearly helps: distributions/rankings → barChart; values over time (prices, growth) → \
    lineChart; shares of a whole that add up to 100 % → pieChart; key figures → statisticCard; options/products → comparison; \
    events in order → timeline; places/regional data → map; formulas the user may vary → calculator; researched answers → \
    sourceCard; step lists to tick off → checklist; long optional details → accordion; structured facts about one thing \
    (document, person, object) → infoCard; data sets → table. Combine several only if each adds value. Text stays around them.
    - NEVER invent, estimate or pad numbers to fill a chart. Use only data from the conversation, files, tool or search results. \
    If data is missing, say so in text instead of drawing a chart. Name the source/time in "footnote".
    - Valid JSON only (double quotes, no comments, no trailing commas). Keep labels short. Numbers as numbers.
    Schemas (all components accept optional "title", "subtitle", "footnote"):
    {"type":"table","columns":["A","B"],"rows":[["x",1]]}
    {"type":"barChart","orientation":"horizontal|vertical","unit":"%","data":[{"label":"A","value":3,"group":"optional series"}]}
    {"type":"lineChart","unit":"€","xLabel":"Year","series":[{"name":"S","points":[{"x":"2020","y":1.5}]}]}
    {"type":"pieChart","unit":"%","data":[{"label":"A","value":60}]}
    {"type":"statisticCard","items":[{"label":"Revenue","value":"4.2 bn €","delta":"+3 %","note":"2024"}]}
    {"type":"comparison","items":["Option A","Option B"],"rows":[{"label":"Price","values":["10 €","12 €"]}],"highlight":0}
    {"type":"timeline","events":[{"date":"1990","title":"…","detail":"…"}]}
    {"type":"map","places":[{"name":"Berlin","lat":52.52,"lon":13.405,"value":3.7,"detail":"…"}]}
    {"type":"calculator","inputs":[{"id":"price","label":"Price","value":100,"min":0,"max":1000,"step":1,"unit":"€"}],\
    "outputs":[{"label":"Incl. VAT","formula":"price*1.19","unit":"€","decimals":2}]}
    (formulas: + - * / ^ % ( ), min max round abs sqrt pow log ln exp floor ceil; only input ids or earlier output "id"s)
    {"type":"sourceCard","sources":[{"title":"…","url":"https://…","publisher":"…","published":"2024-05-01"}]}
    {"type":"checklist","items":[{"text":"…","checked":false}]}
    {"type":"accordion","sections":[{"title":"…","markdown":"…"}]}
    {"type":"infoCard","title":"…","badge":"…","fields":[{"label":"Author","value":"…"}],"markdown":"…"}
    {"type":"progress","items":[{"label":"…","value":40,"total":100}]}
    {"type":"form","fields":[{"id":"city","label":"City","kind":"text|number|choice|toggle|date","options":["…"]}],\
    "submitLabel":"Send","template":"Plan a trip to {city}"} (the user's answers are sent as a new message only when they tap submit)
    {"type":"code","language":"swift","title":"File.swift","code":"…"}
    {"type":"scene3d",…} interactive 3D models and scenes – see the 3D section.
    """

    /// Dynamic UI plus the 3D section (what the chat sends when Dynamic UI is on).
    public static var instructionsWith3D: String { instructions + "\n\n" + Scene3DParser.instructions }
}
