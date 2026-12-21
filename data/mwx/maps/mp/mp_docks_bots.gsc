
// ---- WaW path nodes (309 nodes, from mp_docks.d3dbsp.ents) --------------------------------------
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
	points[points.size] = (-843.4, 2005.7, 140.1);
	points[points.size] = (-1600, 1376, -38.9);
	points[points.size] = (-1600, 1120, -38.9);
	points[points.size] = (-1696, 1248, -38.9);
	points[points.size] = (-1888, 1248, -38.9);
	points[points.size] = (-1344, 1120, -38.9);
	points[points.size] = (-1216, 1072, -40.5);
	points[points.size] = (-960, 1072, -41);
	points[points.size] = (-832, 1120, -41);
	points[points.size] = (-672, 1120, -40.3);
	points[points.size] = (-544, 1088, -39.5);
	points[points.size] = (-1440, 1248, -39.1);
	points[points.size] = (-672, 1248, -34.5);
	points[points.size] = (-496, 1248, -34.5);
	points[points.size] = (-320, 1208, -29.9);
	points[points.size] = (0, 1248, -28);
	points[points.size] = (-192, 1248, -33.3);
	points[points.size] = (256, 1248, -37);
	points[points.size] = (480, 1248, -40.4);
	points[points.size] = (480, 1440, -37.4);
	points[points.size] = (480, 1120, -45.9);
	points[points.size] = (736, 1112, -37.1);
	points[points.size] = (976, 1120, -26.3);
	points[points.size] = (1232, 1120, -22.4);
	points[points.size] = (976, 1376, -27.3);
	points[points.size] = (832, 1408, -29.5);
	points[points.size] = (672, 1424, -46.2);
	points[points.size] = (1184, 1368, -23.2);
	points[points.size] = (1376, 1344, -20);
	points[points.size] = (1376, 1152, -20);
	points[points.size] = (1504, 1344, -17.9);
	points[points.size] = (1504, 1152, -17.9);
	points[points.size] = (1632, 1248, -12.1);
	points[points.size] = (1888, 1248, -3.3);
	points[points.size] = (0, 1056, -42.2);
	points[points.size] = (-192, 1056, -42.1);
	points[points.size] = (192, 1056, -41.5);
	points[points.size] = (0, 1440, -42.2);
	points[points.size] = (-192, 1440, -42.1);
	points[points.size] = (192, 1392, -40.8);
	points[points.size] = (-1600, 1568, -4);
	points[points.size] = (-1856, 1568, -4);
	points[points.size] = (-1984, 1720, -4);
	points[points.size] = (-1600, 1728, -4);
	points[points.size] = (-1472, 1664, -4);
	points[points.size] = (-1224, 1664, -4);
	points[points.size] = (-1088, 1664, -4);
	points[points.size] = (-896, 1600, -4);
	points[points.size] = (-640, 1600, -4);
	points[points.size] = (-448, 1664, -2.2);
	points[points.size] = (-192, 1664, -4);
	points[points.size] = (-192, 1920, -4);
	points[points.size] = (64, 1920, -4);
	points[points.size] = (256, 1920, -4);
	points[points.size] = (256, 1664, -2.1);
	points[points.size] = (32, 1664, -4);
	points[points.size] = (32, 1544, -4);
	points[points.size] = (288, 2144, -4);
	points[points.size] = (-192, 2144, -4);
	points[points.size] = (64, 2144, -4);
	points[points.size] = (-192, 2272, -4);
	points[points.size] = (-504, 2144, -2.1);
	points[points.size] = (-440, 1984, -2.1);
	points[points.size] = (-288, 2272, -3.3);
	points[points.size] = (-432, 2272, 92);
	points[points.size] = (-512, 2272, 92);
	points[points.size] = (-512, 2016, 91);
	points[points.size] = (-520, 1848, 124);
	points[points.size] = (-384, 1848, 124);
	points[points.size] = (-672, 1848, 124);
	points[points.size] = (-672, 2040, 124);
	points[points.size] = (-928, 1848, 124);
	points[points.size] = (-808, 2080, 124);
	points[points.size] = (-864, 1952, 124);
	points[points.size] = (-888, 2080, 118);
	points[points.size] = (-1088, 2080, 68);
	points[points.size] = (-1088, 1928, 24);
	points[points.size] = (-1088, 1792, -4);
	points[points.size] = (512, 2144, -4);
	points[points.size] = (576, 2272, -4);
	points[points.size] = (832, 2272, -4);
	points[points.size] = (1088, 2272, 2.8);
	points[points.size] = (576, 2048, -4);
	points[points.size] = (672, 1920, -4);
	points[points.size] = (672, 1760, -4);
	points[points.size] = (832, 1760, -4);
	points[points.size] = (832, 1920, -4);
	points[points.size] = (832, 2048, -4);
	points[points.size] = (1088, 2048, -4);
	points[points.size] = (1168, 2048, 0.9);
	points[points.size] = (1168, 2144, 5.6);
	points[points.size] = (1088, 1792, -1.8);
	points[points.size] = (1152, 1632, -1.8);
	points[points.size] = (1408, 1632, -1.8);
	points[points.size] = (1504, 1576, -4);
	points[points.size] = (1504, 1456, -11.4);
	points[points.size] = (1600, 1600, -4);
	points[points.size] = (1792, 1600, -4);
	points[points.size] = (1792, 1696, -4);
	points[points.size] = (-1600, 928, -4);
	points[points.size] = (-1472, 864, -4);
	points[points.size] = (-1664, 864, -4);
	points[points.size] = (-1664, 736, -4);
	points[points.size] = (-1920, 744, -4);
	points[points.size] = (-1920, 896, -4);
	points[points.size] = (-1248, 864, -4);
	points[points.size] = (-1224, 608, 1.3);
	points[points.size] = (-1248, 480, -4);
	points[points.size] = (-1248, 280, -4);
	points[points.size] = (-1248, 192, -4);
	points[points.size] = (-992, 280, -4);
	points[points.size] = (-1024, 192, -4);
	points[points.size] = (-872, 268, -3);
	points[points.size] = (-544, 320, -4);
	points[points.size] = (-992, 480, -4);
	points[points.size] = (-840, 480, -4);
	points[points.size] = (-800, 352, -4);
	points[points.size] = (-704, 480, -4);
	points[points.size] = (-704, 320, -4);
	points[points.size] = (-840, 640, 62.7);
	points[points.size] = (-840, 768, 124);
	points[points.size] = (-832, 928, 124);
	points[points.size] = (-576, 928, 124);
	points[points.size] = (-544, 736, 124);
	points[points.size] = (-544, 624, 124);
	points[points.size] = (-736, 624, 124);
	points[points.size] = (-736, 768, 124);
	points[points.size] = (-352, 624, 124);
	points[points.size] = (-352, 752, 124);
	points[points.size] = (384, 256, -4);
	points[points.size] = (384, 512, -4);
	points[points.size] = (384, 704, -4);
	points[points.size] = (640, 768, -4);
	points[points.size] = (384, 896, -4);
	points[points.size] = (640, 896, -4);
	points[points.size] = (128, 256, -4);
	points[points.size] = (-96, 256, -4);
	points[points.size] = (-288, 512, -4);
	points[points.size] = (-320, 320, -4);
	points[points.size] = (-224, 640, -4);
	points[points.size] = (-224, 896, -4);
	points[points.size] = (-352, 896, -4);
	points[points.size] = (-352, 640, -4);
	points[points.size] = (32, 896, -4);
	points[points.size] = (192, 896, -4);
	points[points.size] = (152, 768, -4);
	points[points.size] = (200, 640, -2.9);
	points[points.size] = (160, 448, -5.8);
	points[points.size] = (384, 384, -4);
	points[points.size] = (576, 384, -36);
	points[points.size] = (64, 128, -4);
	points[points.size] = (-96, 96, -4);
	points[points.size] = (64, -160, 2.8);
	points[points.size] = (48, -32, -0.7);
	points[points.size] = (-160, -32, 1.7);
	points[points.size] = (-160, -160, -4);
	points[points.size] = (240, -160, -4);
	points[points.size] = (240, 40, -2.9);
	points[points.size] = (320, -160, -14.7);
	points[points.size] = (576, -160, -36);
	points[points.size] = (576, 96, -36);
	points[points.size] = (416, 96, -36);
	points[points.size] = (384, -64, -36);
	points[points.size] = (448, -160, -36);
	points[points.size] = (576, 224, -36);
	points[points.size] = (704, 224, -36);
	points[points.size] = (960, 224, -36);
	points[points.size] = (960, 480, -36);
	points[points.size] = (768, 480, -36);
	points[points.size] = (704, 416, -36);
	points[points.size] = (704, 288, -36);
	points[points.size] = (480, 384, -4);
	points[points.size] = (936, 560, -36);
	points[points.size] = (936, 664, -4);
	points[points.size] = (896, 896, -4);
	points[points.size] = (1152, 896, -4);
	points[points.size] = (1408, 896, -4);
	points[points.size] = (1504, 896, -4);
	points[points.size] = (1504, 1016, -10.3);
	points[points.size] = (1760, 896, -4);
	points[points.size] = (1760, 784, -4);
	points[points.size] = (960, 768, -4);
	points[points.size] = (-920, 696, -3);
	points[points.size] = (-1104, 696, -3);
	points[points.size] = (-920, 512, -3);
	points[points.size] = (-1104, 488, -3);
	points[points.size] = (-1152, 448, -3);
	points[points.size] = (1152, 1920, -1.8);
	points[points.size] = (-64, 2024, -4);
	points[points.size] = (-720, 208, -4);
	points[points.size] = (-576, 208, -4);
	points[points.size] = (608, 1120, -52.9);
	points[points.size] = (-48, 2224, -4);
	points[points.size] = (480, 768, -4);
	points[points.size] = (504, 1856, 84);
	points[points.size] = (512, 1632, 84);
	points[points.size] = (760, 1632, 84);
	points[points.size] = (864, 1632, 84);
	points[points.size] = (920, -1794, -24);
	points[points.size] = (864, -1794, -20);
	points[points.size] = (800, -1794, -28);
	points[points.size] = (800, -1602, -28);
	points[points.size] = (920, -1602, -28);
	points[points.size] = (800, -1410, -28);
	points[points.size] = (896, -1410, -28);
	points[points.size] = (800, -1154, -28);
	points[points.size] = (896, -1154, -28);
	points[points.size] = (800, -1026, -28);
	points[points.size] = (800, -898, -28);
	points[points.size] = (896, -898, -28);
	points[points.size] = (896, -706, -28);
	points[points.size] = (896, -450, -28);
	points[points.size] = (800, -450, -28);
	points[points.size] = (824, -322, -28);
	points[points.size] = (768, -322, -28);
	points[points.size] = (768, -66, -28);
	points[points.size] = (824, -66, -28);
	points[points.size] = (824, 62, 4);
	points[points.size] = (768, 62, 4);
	points[points.size] = (1476, 2166, 112);
	points[points.size] = (1476, 2130, 112);
	points[points.size] = (1536, 2146, 112);
	points[points.size] = (1744, 2146, 108);
	points[points.size] = (1744, 1890, 108);
	points[points.size] = (960, 2614, 68);
	points[points.size] = (960, 2542, 68);
	points[points.size] = (512, 2614, 68);
	points[points.size] = (512, 2542, 68);
	points[points.size] = (272, 2614, 68);
	points[points.size] = (272, 2542, 68);
	points[points.size] = (200, 2614, 68);
	points[points.size] = (200, 2542, 68);
	points[points.size] = (224, 2438, 68);
	points[points.size] = (184, 2438, 68);
	points[points.size] = (216, 2366, 81);
	points[points.size] = (176, 2366, 81);
	points[points.size] = (192, 2176, -4);
	points[points.size] = (-1792, 2394, 12);
	points[points.size] = (-1792, 2238, 12);
	points[points.size] = (-1892, 2394, 12);
	points[points.size] = (-2024, 2394, 12);
	points[points.size] = (-2024, 2110, 12);
	points[points.size] = (-2024, 1958, 12);
	points[points.size] = (-2024, 66, 12);
	points[points.size] = (-2024, 322, 12);
	points[points.size] = (-2024, 474, 12);
	points[points.size] = (-1792, 190, 12);
	points[points.size] = (-1792, 62, 12);
	points[points.size] = (-1888, 66, 12);
	points[points.size] = (-1888, 194, 12);
	points[points.size] = (-1596, 254, 34);
	points[points.size] = (-1508, 254, 34);
	points[points.size] = (-1596, 182, 34);
	points[points.size] = (-1508, 182, 34);
	points[points.size] = (-1596, 102, 34);
	points[points.size] = (-1508, 102, 34);
	points[points.size] = (-1252, 102, 34);
	points[points.size] = (-996, 102, 34);
	points[points.size] = (-900, 102, 34);
	points[points.size] = (352, 32, -36);
	points[points.size] = (-1216, 752, -0.4);
	points[points.size] = (768, 2614, 68);
	points[points.size] = (768, 2542, 68);
	points[points.size] = (-400, 2144, -2.1);
	points[points.size] = (-1296, 680, 1.8);
	points[points.size] = (160, -40, 9.3);
	points[points.size] = (264, -56, -3.5);
	points[points.size] = (-1784, 736, -4);
	points[points.size] = (-368, 752, -4);
	points[points.size] = (-1440, 1360, -39.1);
	points[points.size] = (-1216, 1408, -40.5);
	points[points.size] = (-1320, 1312, -39.9);
	points[points.size] = (-392, 1088, -40);
	points[points.size] = (-1361, 693, -4);
	points[points.size] = (-1892, 2238, 12);
	points[points.size] = (-2024, 2238, 12);
	points[points.size] = (-232, 384, -4);
	points[points.size] = (-780, 1732, -4);
	points[points.size] = (-1528, 734, 0);
	points[points.size] = (972, 1908, -3.2);
	points[points.size] = (896, 352, -32);
	points[points.size] = (1408, 1920, -4);
	points[points.size] = (-1504, 1824, 64);
	points[points.size] = (1504, 760, -4);
	points[points.size] = (1293.5, 777.5, -4);
	points[points.size] = (832, 764, -4);
	points[points.size] = (68, 388, -96);
	points[points.size] = (256, 288, -4);
	points[points.size] = (-1740, 1792, -4);
	points[points.size] = (1547, 1722, -4);
	points[points.size] = (-288, 1576, 0);
	points[points.size] = (-1712, 1632, -4);
	points[points.size] = (704, 2280, 0);
	points[points.size] = (-760, 1936, 104);
	points[points.size] = (-1017, 634, -23);
	points[points.size] = (652.5, 456, -27.5);
	points[points.size] = (772, 368, 8);
	points[points.size] = (-910.1, 602.6, 4.5);
	points[points.size] = (1048, 1644.5, 4.5);
	points[points.size] = (-788, 1892, 152);
	points[points.size] = (1168, 1800, -24);
	points[points.size] = (-1296, 756, -26);
	points[points.size] = (-64, 1960, -32);
	points[points.size] = (-856.5, 1796, 128.5);
	points[points.size] = (-1410.19, 1417.9, -30.8171);
	points[points.size] = (1494, 1250, 6);
	points[points.size] = (1333.5, 1266, -13.5);
	points[points.size] = (-1268, 352, -31.7);
	points[points.size] = (144.9, 1149.4, -32.8);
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
