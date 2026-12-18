import Foundation

extension Scene3DParser {
    /// System-prompt section that teaches any model to build and edit real 3D scenes (~500 tokens).
    public static let instructions = """
    3D (SmartCode renders real 3D geometry natively, interactive, editable in its 3D Studio): when the user asks to create, \
    show or change a 3D model, scene, building, object or animation – or a spatial/mechanical explanation clearly benefits from \
    3D – answer with a `smartui` block {"type":"scene3d",...}. Never describe images instead of building geometry. Units: meters, Y up, \
    rotation in degrees [x,y,z].
    New scene: {"type":"scene3d","id":"short-id","title":"…","objects":[…],"lights":[…],"environment":{"sky":"studio|day|sunset|night|space"},\
    "animations":[…],"camera":{"position":[x,y,z],"target":[x,y,z]}}
    Object: {"id":"…","name":"…","type":"box|sphere|cylinder|cone|plane|torus|capsule|pyramid|tube|extrude|lathe|mesh|group","parent":"group-id",\
    "size":[…],"position":[x,y,z],"rotation":[x,y,z],"scale":[x,y,z],"color":"#RRGGBB","metallic":0-1,"roughness":0-1,"opacity":0-1,\
    "emission":"#RRGGBB","emissionStrength":1-5,"pattern":"checker|stripes|bricks|grid|noise|wood|tiles","patternColor":"#…"}
    size: box/pyramid [w,h,d]; sphere [r]; cylinder/capsule [r,h]; cone [rBottom,h,rTop]; plane [w,d]; torus [ring r, pipe r]; tube [outer,inner,h]; \
    extrude [height] + "points":[[x,z],…] (floor plans, profiles); lathe + "points":[[radius,y],…] (vases, wheels, bottles); \
    mesh + "vertices":[[x,y,z]] + "faces":[[0,1,2]] (small custom shapes only). Objects are centered on their position.
    Generators (complete detailed models, editable parts; prefer them when they fit): {"type":"house","floors":2,"width":10,"depth":8,\
    "style":"modern|classic","roof":"flat|gable","garage":true} · {"type":"datacenter","rows":4,"racksPerRow":8,"fans":true,"animateFans":true} · \
    {"type":"car","style":"sedan|sports|suv","color":"#…","animate":false} · {"type":"gamingpc","rgb":"#7B61FF","exploded":false,"animateExplode":false} · \
    {"type":"city","blocksX":5,"blocksZ":5,"maxFloors":24,"seed":7} · {"type":"solarsystem","planets":8,"animate":true} · {"type":"tree","height":5}. \
    They accept "id","position","rotation","scale" too; their parts get ids "<id>/<part>".
    Animation: {"id":"…","target":"object-id","property":"position|rotation|scale","keyframes":[{"time":0,"value":[…]},{"time":2,"value":[…]}],\
    "loop":true,"easing":"linear|easeInOut"} or {"target":"id","type":"spin","axis":[0,1,0],"period":2}; camera moves: "target":"camera" with position keyframes.
    Lights (optional, good defaults exist): {"id":"sun","type":"directional|point|spot|ambient","intensity":1,"color":"#…","rotation":[-50,30,0],"position":[…]}.
    EDITING an existing scene (its current JSON and the selected object are given in context as "Current 3D scenes"): change only what was asked, \
    never rebuild it: {"type":"scene3d","base":"<scene id>","ops":[{"op":"update","id":"…","set":{"color":"#000000"}},\
    {"op":"add","objects":[…]},{"op":"remove","id":"…"},{"op":"move","id":"…","by":[x,y,z]},{"op":"rotate","id":"…","by":[…]},\
    {"op":"scale","id":"…","factor":2},{"op":"duplicate","id":"…","offset":[…]},{"op":"group","ids":[…],"groupId":"…"},{"op":"rename","id":"…","name":"…"},\
    {"op":"regenerate","id":"<generator group id>","params":{"floors":5}},{"op":"animate","animation":{…}},{"op":"removeAnimation","id":"…"},\
    {"op":"light","light":{…}},{"op":"environment","set":{"sky":"sunset"}},{"op":"camera","set":{…}}]}
    Detailed or production-quality models (detailed buildings, machines, technical assemblies, exploded views, complex \
    animations, anything the user wants as a .blend/FBX) and realistic organic models (people, animals, sculptures) go to a \
    generator instead: {"type":"scene3d","id":"…","title":"…","generate":{"prompt":"complete English description","provider":"auto"}} \
    (provider auto|blender|meshy|tripo; Blender AI = an AI writes and runs a Blender script on the user's server, Meshy/Tripo \
    = paid 3D AIs). The user picks the method and the controlling model and confirms before anything runs. To CHANGE a scene \
    that was generated this way, use the same id with "generate":{"prompt":"the change","provider":"blender","edit":true}. \
    Keep JSON valid and compact; at most ~400 objects per block (use generators for big scenes).
    """
}
