
// ---- WaW path nodes (281 nodes, from mp_dome.d3dbsp.ents) --------------------------------------
// Written by tools\waw-port\waw-waypoints.py. The map script calls mwx_bw_setup() before
// _load::main() and mwx_bw_override_wander() after it (gen-waw-scripts.py adds both).

mwx_bw_setup()
{
	level.mwx_bots_setup = 1;
	level.mwx_waypoints = mwx_bw_points();
	level.teleportgetactivenodesfunc = ::mwx_bw_nodes;
}

mwx_bw_override_wander()
{
	level.mwx_wander_pending = 1;
	level thread mwx_bw_wait_for_table();
}

mwx_bw_wait_for_table()
{
	level endon( "game_ended" );
	for ( i = 0; i < 600; i++ )
	{
		if ( isdefined( level.bot_random_path_function ) )
		{
			level.bot_random_path_function["allies"] = ::mwx_bw_random_path;
			level.bot_random_path_function["axis"] = ::mwx_bw_random_path;
			level.mwx_wander_done = 1;
			return;
		}
		wait 0.1;
	}
}

mwx_bw_points()
{
	points = [];
	points[points.size] = (48, 656, 168);
	points[points.size] = (48, 440, 168);
	points[points.size] = (-392, 736, 168);
	points[points.size] = (-615, 745, 168);
	points[points.size] = (-482, 520, 168);
	points[points.size] = (-56, 292, 168);
	points[points.size] = (-64, 392, 168);
	points[points.size] = (160, 392, 168);
	points[points.size] = (560, 312, 168);
	points[points.size] = (742, 321, 165);
	points[points.size] = (715, 600, 168);
	points[points.size] = (-787, 800, 256);
	points[points.size] = (816, 968, 268);
	points[points.size] = (941, 1031, 256);
	points[points.size] = (1016, 872, 256);
	points[points.size] = (984, 1164, 256);
	points[points.size] = (905, 1104, 260);
	points[points.size] = (905, 1173, 260);
	points[points.size] = (768, 1096, 268);
	points[points.size] = (609, 910, 256);
	points[points.size] = (624, 1115, 264);
	points[points.size] = (472, 1176, 260);
	points[points.size] = (320, 1136, 256);
	points[points.size] = (184, 1208, 256);
	points[points.size] = (40, 1136, 256);
	points[points.size] = (-136, 1120, 256);
	points[points.size] = (88, 968, 256);
	points[points.size] = (-48, 976, 256);
	points[points.size] = (-296, 1204, 276);
	points[points.size] = (-404, 1092, 256);
	points[points.size] = (-528, 1032, 256);
	points[points.size] = (-592, 888, 256);
	points[points.size] = (-744, 939, 256);
	points[points.size] = (-680, 1088, 272);
	points[points.size] = (-648, 1216, 256);
	points[points.size] = (-856, 1064, 256);
	points[points.size] = (-1000, 992, 256);
	points[points.size] = (-1147, 862, 256);
	points[points.size] = (-1085, 1104, 256);
	points[points.size] = (-1170, 1224, 256);
	points[points.size] = (-1168, 1376, 256);
	points[points.size] = (-1171, 1528, 256);
	points[points.size] = (-1056, 1560, 256);
	points[points.size] = (-984, 1520, 256);
	points[points.size] = (-992, 1640, 256);
	points[points.size] = (-832, 1520, 256);
	points[points.size] = (-840, 1680, 256);
	points[points.size] = (-808, 1600, 256);
	points[points.size] = (-912, 1768, 256);
	points[points.size] = (-935, 1898, 256);
	points[points.size] = (-871, 1844, 256);
	points[points.size] = (-976, 1984, 268);
	points[points.size] = (-806, 2088, 272);
	points[points.size] = (-704, 2208, 276);
	points[points.size] = (-582, 2264, 256);
	points[points.size] = (-392, 2168, 256);
	points[points.size] = (-305, 2240, 272);
	points[points.size] = (-440, 2032, 256);
	points[points.size] = (-608, 2064, 256);
	points[points.size] = (-432, 1880, 256);
	points[points.size] = (-685, 1886, 256);
	points[points.size] = (-504, 1672, 256);
	points[points.size] = (-472, 1496, 260);
	points[points.size] = (-298, 1561, 256);
	points[points.size] = (-312, 1800, 256);
	points[points.size] = (-224, 1752, 256);
	points[points.size] = (-176, 1656, 256);
	points[points.size] = (-192, 1584, 264);
	points[points.size] = (-80, 1656, 256);
	points[points.size] = (80, 1656, 256);
	points[points.size] = (200, 1656, 256);
	points[points.size] = (200, 1776, 256);
	points[points.size] = (298, 1794, 256);
	points[points.size] = (200, 1528, 256);
	points[points.size] = (448, 1880, 256);
	points[points.size] = (480, 2056, 278);
	points[points.size] = (600, 2192, 280);
	points[points.size] = (760, 2184, 268);
	points[points.size] = (880, 2128, 256);
	points[points.size] = (938, 2060, 256);
	points[points.size] = (1027.1, 1994, 256);
	points[points.size] = (1016, 1731, 256);
	points[points.size] = (872, 1596, 256);
	points[points.size] = (1120, 1584, 256);
	points[points.size] = (1173, 1545, 256);
	points[points.size] = (1176, 1456, 312);
	points[points.size] = (1176, 1368, 384);
	points[points.size] = (1184, 1280, 424);
	points[points.size] = (1272, 1272, 424);
	points[points.size] = (1272, 1384, 424);
	points[points.size] = (1281, 1499, 424);
	points[points.size] = (1096, 1536, 424);
	points[points.size] = (928, 1408, 424);
	points[points.size] = (928, 1216, 424);
	points[points.size] = (1008, 1168, 424);
	points[points.size] = (1160, 1168, 424);
	points[points.size] = (320, 1296, 264);
	points[points.size] = (332, 1448, 256);
	points[points.size] = (80, 1288, 280);
	points[points.size] = (24, 1416, 280);
	points[points.size] = (-203, 1472, 268);
	points[points.size] = (624, 1968, 256);
	points[points.size] = (656, 1784, 256);
	points[points.size] = (480, 1656, 256);
	points[points.size] = (672, 1576, 256);
	points[points.size] = (722, 1448, 266);
	points[points.size] = (-91, 1247, 258);
	points[points.size] = (-850, 1992, 256);
	points[points.size] = (916, 1552, 424);
	points[points.size] = (-313, 686, 178);
	points[points.size] = (-420, 2266, 256);
	points[points.size] = (-268, 2130, 272);
	points[points.size] = (-161, 2269, 272);
	points[points.size] = (-160, 2190, 272);
	points[points.size] = (-5, 2201, 272);
	points[points.size] = (-10, 2271, 272);
	points[points.size] = (109, 2273, 272);
	points[points.size] = (263, 2268, 272);
	points[points.size] = (279, 2174, 272);
	points[points.size] = (134, 2175, 272);
	points[points.size] = (319, 1986, 266);
	points[points.size] = (474, 2197, 272);
	points[points.size] = (535, 2293, 272);
	points[points.size] = (697, 2285, 272);
	points[points.size] = (785, 1997, 272);
	points[points.size] = (923, 2204, 256);
	points[points.size] = (1034, 2229, 256);
	points[points.size] = (1015, 1595, 256);
	points[points.size] = (773, 1520, 256);
	points[points.size] = (1249, 1559, 424);
	points[points.size] = (-163, 1385, 258);
	points[points.size] = (-500, 688, 168);
	points[points.size] = (-616, 619, 168);
	points[points.size] = (-701, 1294, 256);
	points[points.size] = (-789, 1286, 256);
	points[points.size] = (-823, 1230, 256);
	points[points.size] = (-813, 1143, 256);
	points[points.size] = (-50, 1084, 256);
	points[points.size] = (367, 1389, 256);
	points[points.size] = (460, 1390, 256);
	points[points.size] = (570, 1390, 256);
	points[points.size] = (670, 1389, 256);
	points[points.size] = (-329, 2547, 258);
	points[points.size] = (-325, 2611, 258);
	points[points.size] = (-330, 2715, 258);
	points[points.size] = (-335, 2859, 258);
	points[points.size] = (-458, 2859, 258);
	points[points.size] = (-337, 2948, 258);
	points[points.size] = (-460, 2948, 258);
	points[points.size] = (-457, 3059, 258);
	points[points.size] = (-431, 3119, 258);
	points[points.size] = (-359, 3121, 258);
	points[points.size] = (-283, 3168, 258);
	points[points.size] = (-259, 3284, 258);
	points[points.size] = (-219, 3474, 258);
	points[points.size] = (-119, 3313, 258);
	points[points.size] = (23, 3438, 258);
	points[points.size] = (-77, 3565, 258);
	points[points.size] = (144, 3571, 258);
	points[points.size] = (-24, 3696, 258);
	points[points.size] = (102, 3695, 258);
	points[points.size] = (-22, 3865, 119);
	points[points.size] = (104, 3864, 119);
	points[points.size] = (-21, 3784, 196);
	points[points.size] = (105, 3783, 196);
	points[points.size] = (-44, 3989, 119);
	points[points.size] = (132, 3989, 119);
	points[points.size] = (217, 4109, 135);
	points[points.size] = (217, 4061, 135);
	points[points.size] = (217, 4009, 135);
	points[points.size] = (-121, 4109, 135);
	points[points.size] = (-121, 4061, 135);
	points[points.size] = (-121, 4009, 135);
	points[points.size] = (306, 3438, 258);
	points[points.size] = (306, 3217, 258);
	points[points.size] = (105, 3217, 258);
	points[points.size] = (466, 3160, 258);
	points[points.size] = (488, 3023, 258);
	points[points.size] = (488, 2887, 258);
	points[points.size] = (484, 2758, 258);
	points[points.size] = (612, 2761, 258);
	points[points.size] = (484, 2602, 258);
	points[points.size] = (612, 2605, 258);
	points[points.size] = (513, 2504, 258);
	points[points.size] = (723, 2657, 258);
	points[points.size] = (820, 2588, 258);
	points[points.size] = (960, 2538, 258);
	points[points.size] = (-43, 4087, 133);
	points[points.size] = (131, 4081, 133);
	points[points.size] = (1016.9, 2882.2, 424);
	points[points.size] = (-702, 800, 256);
	points[points.size] = (-783, 680, 230);
	points[points.size] = (-702, 680, 230);
	points[points.size] = (-780, 557, 211);
	points[points.size] = (-710, 557, 215);
	points[points.size] = (-627.6, 438.9, 177);
	points[points.size] = (-725.6, 453.9, 190);
	points[points.size] = (823.2, 412.2, 190);
	points[points.size] = (724.6, 482.7, 177);
	points[points.size] = (883, 529, 208);
	points[points.size] = (798, 529, 208);
	points[points.size] = (883, 649, 234);
	points[points.size] = (798, 649, 234);
	points[points.size] = (883, 782, 256);
	points[points.size] = (806, 782, 256);
	points[points.size] = (985, 1107, 256);
	points[points.size] = (753, 1363, 256);
	points[points.size] = (767, 1259, 256);
	points[points.size] = (691, 1259, 256);
	points[points.size] = (780, 879, 256);
	points[points.size] = (-653, 1334, 256);
	points[points.size] = (-568, 1342, 256);
	points[points.size] = (-701, 1510, 256);
	points[points.size] = (-736, 1573, 256);
	points[points.size] = (-737, 2066, 272);
	points[points.size] = (-562, 1837, 256);
	points[points.size] = (375, 2148, 272);
	points[points.size] = (935, 1818, 256);
	points[points.size] = (1055.2, 1817, 256);
	points[points.size] = (900, 1865, 424);
	points[points.size] = (1038, 1794, 424);
	points[points.size] = (900, 1684, 424);
	points[points.size] = (1018, 1597, 424);
	points[points.size] = (894, 1503, 424);
	points[points.size] = (727, 753, 168);
	points[points.size] = (558, 676, 168);
	points[points.size] = (540, 768, 168);
	points[points.size] = (603, 395, 168);
	points[points.size] = (598, 628, 168);
	points[points.size] = (460, 304, 168);
	points[points.size] = (404, 356, 168);
	points[points.size] = (256, 352, 168);
	points[points.size] = (160, 308, 168);
	points[points.size] = (276, 968, 256);
	points[points.size] = (452, 964, 256);
	points[points.size] = (276, 836, 184);
	points[points.size] = (456, 836, 184);
	points[points.size] = (-296, 352, 168);
	points[points.size] = (-228, 284, 168);
	points[points.size] = (-360, 284, 168);
	points[points.size] = (-144, 336, 168);
	points[points.size] = (-472, 348, 168);
	points[points.size] = (-504, 396, 168);
	points[points.size] = (-644, 296, 168);
	points[points.size] = (-368, 964, 256);
	points[points.size] = (-232, 948, 256);
	points[points.size] = (-356, 836, 184);
	points[points.size] = (-188, 836, 184);
	points[points.size] = (-176, 732, 168);
	points[points.size] = (-68, 684, 168);
	points[points.size] = (-64, 528, 168);
	points[points.size] = (172, 528, 168);
	points[points.size] = (172, 696, 168);
	points[points.size] = (-296, 1012, 276);
	points[points.size] = (-244, 1100, 276);
	points[points.size] = (0, 1528, 280);
	points[points.size] = (926, 1918, 256);
	points[points.size] = (-574, 2176, 256);
	points[points.size] = (-1089, 1224, 256);
	points[points.size] = (-1087, 1376, 256);
	points[points.size] = (-1090, 1528, 256);
	points[points.size] = (-1154, 1106, 256);
	points[points.size] = (-1144, 1001, 256);
	points[points.size] = (-1021, 854, 256);
	points[points.size] = (1053.1, 2124, 256);
	points[points.size] = (-479, 1402, 260);
	points[points.size] = (-313, 1410, 268);
	points[points.size] = (476.4, 585.7, 192);
	points[points.size] = (486, 459.6, 192);
	points[points.size] = (-189.1, 1973.7, 268);
	points[points.size] = (27, 1040, 235);
	points[points.size] = (38.5, 893.5, 262.5);
	points[points.size] = (354.5, 281, 172.5);
	points[points.size] = (989, 1901, 232);
	points[points.size] = (-601, 382, 135);
	points[points.size] = (-907, 1591, 234);
	points[points.size] = (1004, 1844, 292);
	points[points.size] = (-902, 2009, 292);
	points[points.size] = (988, 2130, 231);
	points[points.size] = (7, 1285, 224);
	points[points.size] = (1070, 1920.5, 262.5);
	return points;
}

// what initbotmapextents() asks for: structs with an origin
mwx_bw_nodes()
{
	out = [];
	points = level.mwx_waypoints;
	if ( !isdefined( points ) )
	{
		points = mwx_bw_points();
	}
	for ( i = 0; i < points.size; i++ )
	{
		n = spawnstruct();
		n.origin = points[i];
		out[out.size] = n;
	}
	return out;
}

mwx_bw_random_path()
{
	points = level.mwx_waypoints;
	if ( !isdefined( points ) || points.size == 0 )
	{
		return 0;
	}
	return self botsetscriptgoal( points[randomint( points.size )], 128, "hunt" );
}
