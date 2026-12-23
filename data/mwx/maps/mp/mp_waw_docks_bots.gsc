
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
	points[points.size] = (-843.400000, 2005.700000, 140.100000);
	points[points.size] = (-1600.000000, 1376.000000, -38.900000);
	points[points.size] = (-1600.000000, 1120.000000, -38.900000);
	points[points.size] = (-1696.000000, 1248.000000, -38.900000);
	points[points.size] = (-1888.000000, 1248.000000, -38.900000);
	points[points.size] = (-1344.000000, 1120.000000, -38.900000);
	points[points.size] = (-1216.000000, 1072.000000, -40.500000);
	points[points.size] = (-960.000000, 1072.000000, -41.000000);
	points[points.size] = (-832.000000, 1120.000000, -41.000000);
	points[points.size] = (-672.000000, 1120.000000, -40.300000);
	points[points.size] = (-544.000000, 1088.000000, -39.500000);
	points[points.size] = (-1440.000000, 1248.000000, -39.100000);
	points[points.size] = (-672.000000, 1248.000000, -34.500000);
	points[points.size] = (-496.000000, 1248.000000, -34.500000);
	points[points.size] = (-320.000000, 1208.000000, -29.900000);
	points[points.size] = (0.000000, 1248.000000, -28.000000);
	points[points.size] = (-192.000000, 1248.000000, -33.300000);
	points[points.size] = (256.000000, 1248.000000, -37.000000);
	points[points.size] = (480.000000, 1248.000000, -40.400000);
	points[points.size] = (480.000000, 1440.000000, -37.400000);
	points[points.size] = (480.000000, 1120.000000, -45.900000);
	points[points.size] = (736.000000, 1112.000000, -37.100000);
	points[points.size] = (976.000000, 1120.000000, -26.300000);
	points[points.size] = (1232.000000, 1120.000000, -22.400000);
	points[points.size] = (976.000000, 1376.000000, -27.300000);
	points[points.size] = (832.000000, 1408.000000, -29.500000);
	points[points.size] = (672.000000, 1424.000000, -46.200000);
	points[points.size] = (1184.000000, 1368.000000, -23.200000);
	points[points.size] = (1376.000000, 1344.000000, -20.000000);
	points[points.size] = (1376.000000, 1152.000000, -20.000000);
	points[points.size] = (1504.000000, 1344.000000, -17.900000);
	points[points.size] = (1504.000000, 1152.000000, -17.900000);
	points[points.size] = (1632.000000, 1248.000000, -12.100000);
	points[points.size] = (1888.000000, 1248.000000, -3.300000);
	points[points.size] = (0.000000, 1056.000000, -42.200000);
	points[points.size] = (-192.000000, 1056.000000, -42.100000);
	points[points.size] = (192.000000, 1056.000000, -41.500000);
	points[points.size] = (0.000000, 1440.000000, -42.200000);
	points[points.size] = (-192.000000, 1440.000000, -42.100000);
	points[points.size] = (192.000000, 1392.000000, -40.800000);
	points[points.size] = (-1600.000000, 1568.000000, -4.000000);
	points[points.size] = (-1856.000000, 1568.000000, -4.000000);
	points[points.size] = (-1984.000000, 1720.000000, -4.000000);
	points[points.size] = (-1600.000000, 1728.000000, -4.000000);
	points[points.size] = (-1472.000000, 1664.000000, -4.000000);
	points[points.size] = (-1224.000000, 1664.000000, -4.000000);
	points[points.size] = (-1088.000000, 1664.000000, -4.000000);
	points[points.size] = (-896.000000, 1600.000000, -4.000000);
	points[points.size] = (-640.000000, 1600.000000, -4.000000);
	points[points.size] = (-448.000000, 1664.000000, -2.200000);
	points[points.size] = (-192.000000, 1664.000000, -4.000000);
	points[points.size] = (-192.000000, 1920.000000, -4.000000);
	points[points.size] = (64.000000, 1920.000000, -4.000000);
	points[points.size] = (256.000000, 1920.000000, -4.000000);
	points[points.size] = (256.000000, 1664.000000, -2.100000);
	points[points.size] = (32.000000, 1664.000000, -4.000000);
	points[points.size] = (32.000000, 1544.000000, -4.000000);
	points[points.size] = (288.000000, 2144.000000, -4.000000);
	points[points.size] = (-192.000000, 2144.000000, -4.000000);
	points[points.size] = (64.000000, 2144.000000, -4.000000);
	points[points.size] = (-192.000000, 2272.000000, -4.000000);
	points[points.size] = (-504.000000, 2144.000000, -2.100000);
	points[points.size] = (-440.000000, 1984.000000, -2.100000);
	points[points.size] = (-288.000000, 2272.000000, -3.300000);
	points[points.size] = (-432.000000, 2272.000000, 92.000000);
	points[points.size] = (-512.000000, 2272.000000, 92.000000);
	points[points.size] = (-512.000000, 2016.000000, 91.000000);
	points[points.size] = (-520.000000, 1848.000000, 124.000000);
	points[points.size] = (-384.000000, 1848.000000, 124.000000);
	points[points.size] = (-672.000000, 1848.000000, 124.000000);
	points[points.size] = (-672.000000, 2040.000000, 124.000000);
	points[points.size] = (-928.000000, 1848.000000, 124.000000);
	points[points.size] = (-808.000000, 2080.000000, 124.000000);
	points[points.size] = (-864.000000, 1952.000000, 124.000000);
	points[points.size] = (-888.000000, 2080.000000, 118.000000);
	points[points.size] = (-1088.000000, 2080.000000, 68.000000);
	points[points.size] = (-1088.000000, 1928.000000, 24.000000);
	points[points.size] = (-1088.000000, 1792.000000, -4.000000);
	points[points.size] = (512.000000, 2144.000000, -4.000000);
	points[points.size] = (576.000000, 2272.000000, -4.000000);
	points[points.size] = (832.000000, 2272.000000, -4.000000);
	points[points.size] = (1088.000000, 2272.000000, 2.800000);
	points[points.size] = (576.000000, 2048.000000, -4.000000);
	points[points.size] = (672.000000, 1920.000000, -4.000000);
	points[points.size] = (672.000000, 1760.000000, -4.000000);
	points[points.size] = (832.000000, 1760.000000, -4.000000);
	points[points.size] = (832.000000, 1920.000000, -4.000000);
	points[points.size] = (832.000000, 2048.000000, -4.000000);
	points[points.size] = (1088.000000, 2048.000000, -4.000000);
	points[points.size] = (1168.000000, 2048.000000, 0.900000);
	points[points.size] = (1168.000000, 2144.000000, 5.600000);
	points[points.size] = (1088.000000, 1792.000000, -1.800000);
	points[points.size] = (1152.000000, 1632.000000, -1.800000);
	points[points.size] = (1408.000000, 1632.000000, -1.800000);
	points[points.size] = (1504.000000, 1576.000000, -4.000000);
	points[points.size] = (1504.000000, 1456.000000, -11.400000);
	points[points.size] = (1600.000000, 1600.000000, -4.000000);
	points[points.size] = (1792.000000, 1600.000000, -4.000000);
	points[points.size] = (1792.000000, 1696.000000, -4.000000);
	points[points.size] = (-1600.000000, 928.000000, -4.000000);
	points[points.size] = (-1472.000000, 864.000000, -4.000000);
	points[points.size] = (-1664.000000, 864.000000, -4.000000);
	points[points.size] = (-1664.000000, 736.000000, -4.000000);
	points[points.size] = (-1920.000000, 744.000000, -4.000000);
	points[points.size] = (-1920.000000, 896.000000, -4.000000);
	points[points.size] = (-1248.000000, 864.000000, -4.000000);
	points[points.size] = (-1224.000000, 608.000000, 1.300000);
	points[points.size] = (-1248.000000, 480.000000, -4.000000);
	points[points.size] = (-1248.000000, 280.000000, -4.000000);
	points[points.size] = (-1248.000000, 192.000000, -4.000000);
	points[points.size] = (-992.000000, 280.000000, -4.000000);
	points[points.size] = (-1024.000000, 192.000000, -4.000000);
	points[points.size] = (-872.000000, 268.000000, -3.000000);
	points[points.size] = (-544.000000, 320.000000, -4.000000);
	points[points.size] = (-992.000000, 480.000000, -4.000000);
	points[points.size] = (-840.000000, 480.000000, -4.000000);
	points[points.size] = (-800.000000, 352.000000, -4.000000);
	points[points.size] = (-704.000000, 480.000000, -4.000000);
	points[points.size] = (-704.000000, 320.000000, -4.000000);
	points[points.size] = (-840.000000, 640.000000, 62.700000);
	points[points.size] = (-840.000000, 768.000000, 124.000000);
	points[points.size] = (-832.000000, 928.000000, 124.000000);
	points[points.size] = (-576.000000, 928.000000, 124.000000);
	points[points.size] = (-544.000000, 736.000000, 124.000000);
	points[points.size] = (-544.000000, 624.000000, 124.000000);
	points[points.size] = (-736.000000, 624.000000, 124.000000);
	points[points.size] = (-736.000000, 768.000000, 124.000000);
	points[points.size] = (-352.000000, 624.000000, 124.000000);
	points[points.size] = (-352.000000, 752.000000, 124.000000);
	points[points.size] = (384.000000, 256.000000, -4.000000);
	points[points.size] = (384.000000, 512.000000, -4.000000);
	points[points.size] = (384.000000, 704.000000, -4.000000);
	points[points.size] = (640.000000, 768.000000, -4.000000);
	points[points.size] = (384.000000, 896.000000, -4.000000);
	points[points.size] = (640.000000, 896.000000, -4.000000);
	points[points.size] = (128.000000, 256.000000, -4.000000);
	points[points.size] = (-96.000000, 256.000000, -4.000000);
	points[points.size] = (-288.000000, 512.000000, -4.000000);
	points[points.size] = (-320.000000, 320.000000, -4.000000);
	points[points.size] = (-224.000000, 640.000000, -4.000000);
	points[points.size] = (-224.000000, 896.000000, -4.000000);
	points[points.size] = (-352.000000, 896.000000, -4.000000);
	points[points.size] = (-352.000000, 640.000000, -4.000000);
	points[points.size] = (32.000000, 896.000000, -4.000000);
	points[points.size] = (192.000000, 896.000000, -4.000000);
	points[points.size] = (152.000000, 768.000000, -4.000000);
	points[points.size] = (200.000000, 640.000000, -2.900000);
	points[points.size] = (160.000000, 448.000000, -5.800000);
	points[points.size] = (384.000000, 384.000000, -4.000000);
	points[points.size] = (576.000000, 384.000000, -36.000000);
	points[points.size] = (64.000000, 128.000000, -4.000000);
	points[points.size] = (-96.000000, 96.000000, -4.000000);
	points[points.size] = (64.000000, -160.000000, 2.800000);
	points[points.size] = (48.000000, -32.000000, -0.700000);
	points[points.size] = (-160.000000, -32.000000, 1.700000);
	points[points.size] = (-160.000000, -160.000000, -4.000000);
	points[points.size] = (240.000000, -160.000000, -4.000000);
	points[points.size] = (240.000000, 40.000000, -2.900000);
	points[points.size] = (320.000000, -160.000000, -14.700000);
	points[points.size] = (576.000000, -160.000000, -36.000000);
	points[points.size] = (576.000000, 96.000000, -36.000000);
	points[points.size] = (416.000000, 96.000000, -36.000000);
	points[points.size] = (384.000000, -64.000000, -36.000000);
	points[points.size] = (448.000000, -160.000000, -36.000000);
	points[points.size] = (576.000000, 224.000000, -36.000000);
	points[points.size] = (704.000000, 224.000000, -36.000000);
	points[points.size] = (960.000000, 224.000000, -36.000000);
	points[points.size] = (960.000000, 480.000000, -36.000000);
	points[points.size] = (768.000000, 480.000000, -36.000000);
	points[points.size] = (704.000000, 416.000000, -36.000000);
	points[points.size] = (704.000000, 288.000000, -36.000000);
	points[points.size] = (480.000000, 384.000000, -4.000000);
	points[points.size] = (936.000000, 560.000000, -36.000000);
	points[points.size] = (936.000000, 664.000000, -4.000000);
	points[points.size] = (896.000000, 896.000000, -4.000000);
	points[points.size] = (1152.000000, 896.000000, -4.000000);
	points[points.size] = (1408.000000, 896.000000, -4.000000);
	points[points.size] = (1504.000000, 896.000000, -4.000000);
	points[points.size] = (1504.000000, 1016.000000, -10.300000);
	points[points.size] = (1760.000000, 896.000000, -4.000000);
	points[points.size] = (1760.000000, 784.000000, -4.000000);
	points[points.size] = (960.000000, 768.000000, -4.000000);
	points[points.size] = (-920.000000, 696.000000, -3.000000);
	points[points.size] = (-1104.000000, 696.000000, -3.000000);
	points[points.size] = (-920.000000, 512.000000, -3.000000);
	points[points.size] = (-1104.000000, 488.000000, -3.000000);
	points[points.size] = (-1152.000000, 448.000000, -3.000000);
	points[points.size] = (1152.000000, 1920.000000, -1.800000);
	points[points.size] = (-64.000000, 2024.000000, -4.000000);
	points[points.size] = (-720.000000, 208.000000, -4.000000);
	points[points.size] = (-576.000000, 208.000000, -4.000000);
	points[points.size] = (608.000000, 1120.000000, -52.900000);
	points[points.size] = (-48.000000, 2224.000000, -4.000000);
	points[points.size] = (480.000000, 768.000000, -4.000000);
	points[points.size] = (504.000000, 1856.000000, 84.000000);
	points[points.size] = (512.000000, 1632.000000, 84.000000);
	points[points.size] = (760.000000, 1632.000000, 84.000000);
	points[points.size] = (864.000000, 1632.000000, 84.000000);
	points[points.size] = (920.000000, -1794.000000, -24.000000);
	points[points.size] = (864.000000, -1794.000000, -20.000000);
	points[points.size] = (800.000000, -1794.000000, -28.000000);
	points[points.size] = (800.000000, -1602.000000, -28.000000);
	points[points.size] = (920.000000, -1602.000000, -28.000000);
	points[points.size] = (800.000000, -1410.000000, -28.000000);
	points[points.size] = (896.000000, -1410.000000, -28.000000);
	points[points.size] = (800.000000, -1154.000000, -28.000000);
	points[points.size] = (896.000000, -1154.000000, -28.000000);
	points[points.size] = (800.000000, -1026.000000, -28.000000);
	points[points.size] = (800.000000, -898.000000, -28.000000);
	points[points.size] = (896.000000, -898.000000, -28.000000);
	points[points.size] = (896.000000, -706.000000, -28.000000);
	points[points.size] = (896.000000, -450.000000, -28.000000);
	points[points.size] = (800.000000, -450.000000, -28.000000);
	points[points.size] = (824.000000, -322.000000, -28.000000);
	points[points.size] = (768.000000, -322.000000, -28.000000);
	points[points.size] = (768.000000, -66.000000, -28.000000);
	points[points.size] = (824.000000, -66.000000, -28.000000);
	points[points.size] = (824.000000, 62.000000, 4.000000);
	points[points.size] = (768.000000, 62.000000, 4.000000);
	points[points.size] = (1476.000000, 2166.000000, 112.000000);
	points[points.size] = (1476.000000, 2130.000000, 112.000000);
	points[points.size] = (1536.000000, 2146.000000, 112.000000);
	points[points.size] = (1744.000000, 2146.000000, 108.000000);
	points[points.size] = (1744.000000, 1890.000000, 108.000000);
	points[points.size] = (960.000000, 2614.000000, 68.000000);
	points[points.size] = (960.000000, 2542.000000, 68.000000);
	points[points.size] = (512.000000, 2614.000000, 68.000000);
	points[points.size] = (512.000000, 2542.000000, 68.000000);
	points[points.size] = (272.000000, 2614.000000, 68.000000);
	points[points.size] = (272.000000, 2542.000000, 68.000000);
	points[points.size] = (200.000000, 2614.000000, 68.000000);
	points[points.size] = (200.000000, 2542.000000, 68.000000);
	points[points.size] = (224.000000, 2438.000000, 68.000000);
	points[points.size] = (184.000000, 2438.000000, 68.000000);
	points[points.size] = (216.000000, 2366.000000, 81.000000);
	points[points.size] = (176.000000, 2366.000000, 81.000000);
	points[points.size] = (192.000000, 2176.000000, -4.000000);
	points[points.size] = (-1792.000000, 2394.000000, 12.000000);
	points[points.size] = (-1792.000000, 2238.000000, 12.000000);
	points[points.size] = (-1892.000000, 2394.000000, 12.000000);
	points[points.size] = (-2024.000000, 2394.000000, 12.000000);
	points[points.size] = (-2024.000000, 2110.000000, 12.000000);
	points[points.size] = (-2024.000000, 1958.000000, 12.000000);
	points[points.size] = (-2024.000000, 66.000000, 12.000000);
	points[points.size] = (-2024.000000, 322.000000, 12.000000);
	points[points.size] = (-2024.000000, 474.000000, 12.000000);
	points[points.size] = (-1792.000000, 190.000000, 12.000000);
	points[points.size] = (-1792.000000, 62.000000, 12.000000);
	points[points.size] = (-1888.000000, 66.000000, 12.000000);
	points[points.size] = (-1888.000000, 194.000000, 12.000000);
	points[points.size] = (-1596.000000, 254.000000, 34.000000);
	points[points.size] = (-1508.000000, 254.000000, 34.000000);
	points[points.size] = (-1596.000000, 182.000000, 34.000000);
	points[points.size] = (-1508.000000, 182.000000, 34.000000);
	points[points.size] = (-1596.000000, 102.000000, 34.000000);
	points[points.size] = (-1508.000000, 102.000000, 34.000000);
	points[points.size] = (-1252.000000, 102.000000, 34.000000);
	points[points.size] = (-996.000000, 102.000000, 34.000000);
	points[points.size] = (-900.000000, 102.000000, 34.000000);
	points[points.size] = (352.000000, 32.000000, -36.000000);
	points[points.size] = (-1216.000000, 752.000000, -0.400000);
	points[points.size] = (768.000000, 2614.000000, 68.000000);
	points[points.size] = (768.000000, 2542.000000, 68.000000);
	points[points.size] = (-400.000000, 2144.000000, -2.100000);
	points[points.size] = (-1296.000000, 680.000000, 1.800000);
	points[points.size] = (160.000000, -40.000000, 9.300000);
	points[points.size] = (264.000000, -56.000000, -3.500000);
	points[points.size] = (-1784.000000, 736.000000, -4.000000);
	points[points.size] = (-368.000000, 752.000000, -4.000000);
	points[points.size] = (-1440.000000, 1360.000000, -39.100000);
	points[points.size] = (-1216.000000, 1408.000000, -40.500000);
	points[points.size] = (-1320.000000, 1312.000000, -39.900000);
	points[points.size] = (-392.000000, 1088.000000, -40.000000);
	points[points.size] = (-1361.000000, 693.000000, -4.000000);
	points[points.size] = (-1892.000000, 2238.000000, 12.000000);
	points[points.size] = (-2024.000000, 2238.000000, 12.000000);
	points[points.size] = (-232.000000, 384.000000, -4.000000);
	points[points.size] = (-780.000000, 1732.000000, -4.000000);
	points[points.size] = (-1528.000000, 734.000000, 0.000000);
	points[points.size] = (972.000000, 1908.000000, -3.200000);
	points[points.size] = (896.000000, 352.000000, -32.000000);
	points[points.size] = (1408.000000, 1920.000000, -4.000000);
	points[points.size] = (-1504.000000, 1824.000000, 64.000000);
	points[points.size] = (1504.000000, 760.000000, -4.000000);
	points[points.size] = (1293.500000, 777.500000, -4.000000);
	points[points.size] = (832.000000, 764.000000, -4.000000);
	points[points.size] = (68.000000, 388.000000, -96.000000);
	points[points.size] = (256.000000, 288.000000, -4.000000);
	points[points.size] = (-1740.000000, 1792.000000, -4.000000);
	points[points.size] = (1547.000000, 1722.000000, -4.000000);
	points[points.size] = (-288.000000, 1576.000000, 0.000000);
	points[points.size] = (-1712.000000, 1632.000000, -4.000000);
	points[points.size] = (704.000000, 2280.000000, 0.000000);
	points[points.size] = (-760.000000, 1936.000000, 104.000000);
	points[points.size] = (-1017.000000, 634.000000, -23.000000);
	points[points.size] = (652.500000, 456.000000, -27.500000);
	points[points.size] = (772.000000, 368.000000, 8.000000);
	points[points.size] = (-910.100000, 602.600000, 4.500000);
	points[points.size] = (1048.000000, 1644.500000, 4.500000);
	points[points.size] = (-788.000000, 1892.000000, 152.000000);
	points[points.size] = (1168.000000, 1800.000000, -24.000000);
	points[points.size] = (-1296.000000, 756.000000, -26.000000);
	points[points.size] = (-64.000000, 1960.000000, -32.000000);
	points[points.size] = (-856.500000, 1796.000000, 128.500000);
	points[points.size] = (-1410.190000, 1417.900000, -30.817100);
	points[points.size] = (1494.000000, 1250.000000, 6.000000);
	points[points.size] = (1333.500000, 1266.000000, -13.500000);
	points[points.size] = (-1268.000000, 352.000000, -31.700000);
	points[points.size] = (144.900000, 1149.400000, -32.800000);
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
