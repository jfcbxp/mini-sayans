class_name MSData
extends RefCounted
# Constantes do Mini Sayans (mesmos valores da versão HTML aprovada)
const WORLD := Vector2(4800, 3200)
const CELL := 256.0
const FORM_NAMES := ["Base","Fúria","SSJ1","SSJ2","SSJ3","SSJ4","God","Blue","Blue Evolution","Instinto Superior Incompleto","Instinto Superior Completo","Ultra Ego"]
const FORM_SHORT := ["Base","Fúria","SSJ1","SSJ2","SSJ3","SSJ4","God","Blue","Blue Evo.","Instinto Incomp.","Instinto Completo","Ultra Ego"]
const FORM_MULT := [1.0,1.5,2.5,3.5,5.0,6.0,7.0,10.0,14.0,18.0,24.0,32.0]
const FORM_DRAIN := [0.0,1.1,1.5,1.9,2.5,2.8,3.0,3.75,4.6,5.6,6.8,8.2]
const UNLOCK := [0,1400,2200,3200,4500,5300,6000,8000,10200,13200,16800,21500]
const FORM_HAIR := ["","", "gold","gold","gold","","red","blue","blueevo","uisign","silver","ego"]
const FORM_HEX := ["#ffffff","#ff5722","#ffd94d","#ffe14d","#ffcf1f","#ff2a4d","#ff3d2e","#4dd8ff","#3d7bff","#a9c3ea","#eef4ff","#e879f9"]
const BEAM_NAMES := ["azul","dourado","vermelho","roxo","verde","rosa","ciano"]
const BEAM_HEX := ["#29b6f6","#ffb300","#ff5722","#a855f7","#2ee66b","#ff4fc3","#00e5e5"]
# 9 estilos (iguais ao HTML): nome, escala x/y frente, escala lado,
# kind, cap ("hair"/"skin"), juba largura/altura, dy, capRx, capTop
const HAIR_STYLES := [
	["Espetado",1.0,1.0,1.0,1.0,"spiky","hair",1.0,1.0,0.0,0.335,0.40],
	["Chama Alta",0.70,1.78,0.62,1.62,"flame","skin",0.70,1.20,0.0,0.30,0.40],
	["Curto Bagunçado",1.14,0.60,1.06,0.64,"messy","hair",1.14,0.86,0.0,0.335,0.40],
	["Liso Repartido",1.14,0.66,1.02,0.68,"smooth","hair",0.92,1.10,0.0,0.335,0.40],
	["Selvagem",1.36,1.26,1.22,1.18,"wild","hair",1.40,1.14,0.0,0.335,0.40],
	["Arrepiado",1.04,1.40,0.98,1.30,"swept","skin",1.04,1.10,0.0,0.335,0.40],
	["Moicano",0.42,1.48,1.06,1.20,"mohawk","skin",0.48,1.06,0.0,0.26,0.46],
	["Rabo de Cavalo",0.94,0.58,0.86,0.60,"pony","hair",0.58,1.04,0.01,0.335,0.40],
	["Raspado",0.90,0.30,0.84,0.34,"buzz","hair",0.72,0.80,0.015,0.305,0.58]]
const FRAME_DIR := "FBSFFFFBBBBSSSSSSFBSSSSSSFBSFFF"
const HAIR_RGB := {"black": Color8(30,30,40), "gold": Color8(255,205,40),
	"red": Color8(238,52,34), "blue": Color8(64,196,255),
	"blueevo": Color8(28,72,255), "silver": Color8(228,238,250),
	"uisign": Color8(34,36,48), "ego": Color8(148,30,205)}
static func frame_ay(i: int) -> float:
	return 0.5 if i >= 20 and i <= 22 else (0.62 if i == 30 else 222.0/256.0)
# frames do body/hair (grade 8x4)
const FR_IDLE_F := 0; const FR_IDLE_B := 1; const FR_IDLE_S := 2
const FR_WALK_F := [3,4,5,6]; const FR_WALK_B := [7,8,9,10]
const FR_RUN_S := [11,12,13,14,15,16]
const FR_FLY_F := 17; const FR_FLY_B := 18; const FR_HOVER := 19
const FR_FLY_S := [20,21,22]
const FR_PUNCH_S := 23; const FR_BEAM_S := 24; const FR_BEAM_F := 25; const FR_BEAM_B := 26
const FR_CHARGE := 27; const FR_POWERUP := 28; const FR_HURT := 29; const FR_DOWN := 30
const FRAME_HEAD := [[0.256,0.109,0.391,0.231],[0.274,0.110,0.379,0.278],[0.356,0.102,0.350,0.237],[0.253,0.087,0.394,0.271],[0.239,0.098,0.428,0.257],[0.264,0.098,0.397,0.233],[0.250,0.095,0.404,0.260],[0.273,0.121,0.384,0.250],[0.270,0.113,0.387,0.257],[0.269,0.113,0.373,0.257],[0.277,0.119,0.370,0.264],[0.470,0.205,0.380,0.260],[0.496,0.211,0.336,0.264],[0.495,0.145,0.322,0.267],[0.471,0.170,0.356,0.260],[0.463,0.194,0.363,0.230],[0.492,0.179,0.350,0.247],[0.282,0.128,0.388,0.246],[0.249,0.138,0.399,0.266],[0.405,0.145,0.384,0.257],[0.485,0.256,0.350,0.264],[0.483,0.274,0.339,0.243],[0.495,0.274,0.363,0.240],[0.308,0.178,0.370,0.240],[0.320,0.097,0.378,0.280],[0.297,0.098,0.434,0.287],[0.275,0.110,0.394,0.290],[0.407,0.130,0.362,0.274],[0.329,0.163,0.376,0.246],[0.262,0.182,0.284,0.263],[0.637,0.359,0.240,0.260]]
# cenário (grade 6x3)
const SC_GRASS:=0; const SC_FLOWER:=1; const SC_DIRT:=2; const SC_CRATER:=3
const SC_CRATER_EDGE:=4; const SC_CRACKED:=5; const SC_WATER:=6; const SC_SHORE:=7
const SC_SAND:=8; const SC_BURNT:=9; const SC_BIGTREE:=10; const SC_PINE:=11
const SC_STUMP:=12; const SC_BIGROCK:=13; const SC_SMALLROCK:=14; const SC_RUBBLE:=15
const SC_BUSH:=16; const SC_FLOWERPATCH:=17
static func max_hp_for(bp_base: float, form: int) -> float:
	return round(300.0 * pow(maxf(bp_base * FORM_MULT[form], 1000.0) / 1000.0, 0.42))
static func power_scale(eff: float) -> float:
	var raw := 0.34 * pow(maxf(eff, 1.0) / 620.0, 0.42)
	if raw > 2.55: raw = 2.55 + (raw - 2.55) * 0.45
	return clampf(raw, 0.30, 4.15)
