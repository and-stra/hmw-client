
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
	points[points.size] = (48.000000, 656.000000, 168.000000);
	points[points.size] = (48.000000, 440.000000, 168.000000);
	points[points.size] = (-392.000000, 736.000000, 168.000000);
	points[points.size] = (-615.000000, 745.000000, 168.000000);
	points[points.size] = (-482.000000, 520.000000, 168.000000);
	points[points.size] = (-56.000000, 292.000000, 168.000000);
	points[points.size] = (-64.000000, 392.000000, 168.000000);
	points[points.size] = (160.000000, 392.000000, 168.000000);
	points[points.size] = (560.000000, 312.000000, 168.000000);
	points[points.size] = (742.000000, 321.000000, 165.000000);
	points[points.size] = (715.000000, 600.000000, 168.000000);
	points[points.size] = (-787.000000, 800.000000, 256.000000);
	points[points.size] = (816.000000, 968.000000, 268.000000);
	points[points.size] = (941.000000, 1031.000000, 256.000000);
	points[points.size] = (1016.000000, 872.000000, 256.000000);
	points[points.size] = (984.000000, 1164.000000, 256.000000);
	points[points.size] = (905.000000, 1104.000000, 260.000000);
	points[points.size] = (905.000000, 1173.000000, 260.000000);
	points[points.size] = (768.000000, 1096.000000, 268.000000);
	points[points.size] = (609.000000, 910.000000, 256.000000);
	points[points.size] = (624.000000, 1115.000000, 264.000000);
	points[points.size] = (472.000000, 1176.000000, 260.000000);
	points[points.size] = (320.000000, 1136.000000, 256.000000);
	points[points.size] = (184.000000, 1208.000000, 256.000000);
	points[points.size] = (40.000000, 1136.000000, 256.000000);
	points[points.size] = (-136.000000, 1120.000000, 256.000000);
	points[points.size] = (88.000000, 968.000000, 256.000000);
	points[points.size] = (-48.000000, 976.000000, 256.000000);
	points[points.size] = (-296.000000, 1204.000000, 276.000000);
	points[points.size] = (-404.000000, 1092.000000, 256.000000);
	points[points.size] = (-528.000000, 1032.000000, 256.000000);
	points[points.size] = (-592.000000, 888.000000, 256.000000);
	points[points.size] = (-744.000000, 939.000000, 256.000000);
	points[points.size] = (-680.000000, 1088.000000, 272.000000);
	points[points.size] = (-648.000000, 1216.000000, 256.000000);
	points[points.size] = (-856.000000, 1064.000000, 256.000000);
	points[points.size] = (-1000.000000, 992.000000, 256.000000);
	points[points.size] = (-1147.000000, 862.000000, 256.000000);
	points[points.size] = (-1085.000000, 1104.000000, 256.000000);
	points[points.size] = (-1170.000000, 1224.000000, 256.000000);
	points[points.size] = (-1168.000000, 1376.000000, 256.000000);
	points[points.size] = (-1171.000000, 1528.000000, 256.000000);
	points[points.size] = (-1056.000000, 1560.000000, 256.000000);
	points[points.size] = (-984.000000, 1520.000000, 256.000000);
	points[points.size] = (-992.000000, 1640.000000, 256.000000);
	points[points.size] = (-832.000000, 1520.000000, 256.000000);
	points[points.size] = (-840.000000, 1680.000000, 256.000000);
	points[points.size] = (-808.000000, 1600.000000, 256.000000);
	points[points.size] = (-912.000000, 1768.000000, 256.000000);
	points[points.size] = (-935.000000, 1898.000000, 256.000000);
	points[points.size] = (-871.000000, 1844.000000, 256.000000);
	points[points.size] = (-976.000000, 1984.000000, 268.000000);
	points[points.size] = (-806.000000, 2088.000000, 272.000000);
	points[points.size] = (-704.000000, 2208.000000, 276.000000);
	points[points.size] = (-582.000000, 2264.000000, 256.000000);
	points[points.size] = (-392.000000, 2168.000000, 256.000000);
	points[points.size] = (-305.000000, 2240.000000, 272.000000);
	points[points.size] = (-440.000000, 2032.000000, 256.000000);
	points[points.size] = (-608.000000, 2064.000000, 256.000000);
	points[points.size] = (-432.000000, 1880.000000, 256.000000);
	points[points.size] = (-685.000000, 1886.000000, 256.000000);
	points[points.size] = (-504.000000, 1672.000000, 256.000000);
	points[points.size] = (-472.000000, 1496.000000, 260.000000);
	points[points.size] = (-298.000000, 1561.000000, 256.000000);
	points[points.size] = (-312.000000, 1800.000000, 256.000000);
	points[points.size] = (-224.000000, 1752.000000, 256.000000);
	points[points.size] = (-176.000000, 1656.000000, 256.000000);
	points[points.size] = (-192.000000, 1584.000000, 264.000000);
	points[points.size] = (-80.000000, 1656.000000, 256.000000);
	points[points.size] = (80.000000, 1656.000000, 256.000000);
	points[points.size] = (200.000000, 1656.000000, 256.000000);
	points[points.size] = (200.000000, 1776.000000, 256.000000);
	points[points.size] = (298.000000, 1794.000000, 256.000000);
	points[points.size] = (200.000000, 1528.000000, 256.000000);
	points[points.size] = (448.000000, 1880.000000, 256.000000);
	points[points.size] = (480.000000, 2056.000000, 278.000000);
	points[points.size] = (600.000000, 2192.000000, 280.000000);
	points[points.size] = (760.000000, 2184.000000, 268.000000);
	points[points.size] = (880.000000, 2128.000000, 256.000000);
	points[points.size] = (938.000000, 2060.000000, 256.000000);
	points[points.size] = (1027.100000, 1994.000000, 256.000000);
	points[points.size] = (1016.000000, 1731.000000, 256.000000);
	points[points.size] = (872.000000, 1596.000000, 256.000000);
	points[points.size] = (1120.000000, 1584.000000, 256.000000);
	points[points.size] = (1173.000000, 1545.000000, 256.000000);
	points[points.size] = (1176.000000, 1456.000000, 312.000000);
	points[points.size] = (1176.000000, 1368.000000, 384.000000);
	points[points.size] = (1184.000000, 1280.000000, 424.000000);
	points[points.size] = (1272.000000, 1272.000000, 424.000000);
	points[points.size] = (1272.000000, 1384.000000, 424.000000);
	points[points.size] = (1281.000000, 1499.000000, 424.000000);
	points[points.size] = (1096.000000, 1536.000000, 424.000000);
	points[points.size] = (928.000000, 1408.000000, 424.000000);
	points[points.size] = (928.000000, 1216.000000, 424.000000);
	points[points.size] = (1008.000000, 1168.000000, 424.000000);
	points[points.size] = (1160.000000, 1168.000000, 424.000000);
	points[points.size] = (320.000000, 1296.000000, 264.000000);
	points[points.size] = (332.000000, 1448.000000, 256.000000);
	points[points.size] = (80.000000, 1288.000000, 280.000000);
	points[points.size] = (24.000000, 1416.000000, 280.000000);
	points[points.size] = (-203.000000, 1472.000000, 268.000000);
	points[points.size] = (624.000000, 1968.000000, 256.000000);
	points[points.size] = (656.000000, 1784.000000, 256.000000);
	points[points.size] = (480.000000, 1656.000000, 256.000000);
	points[points.size] = (672.000000, 1576.000000, 256.000000);
	points[points.size] = (722.000000, 1448.000000, 266.000000);
	points[points.size] = (-91.000000, 1247.000000, 258.000000);
	points[points.size] = (-850.000000, 1992.000000, 256.000000);
	points[points.size] = (916.000000, 1552.000000, 424.000000);
	points[points.size] = (-313.000000, 686.000000, 178.000000);
	points[points.size] = (-420.000000, 2266.000000, 256.000000);
	points[points.size] = (-268.000000, 2130.000000, 272.000000);
	points[points.size] = (-161.000000, 2269.000000, 272.000000);
	points[points.size] = (-160.000000, 2190.000000, 272.000000);
	points[points.size] = (-5.000000, 2201.000000, 272.000000);
	points[points.size] = (-10.000000, 2271.000000, 272.000000);
	points[points.size] = (109.000000, 2273.000000, 272.000000);
	points[points.size] = (263.000000, 2268.000000, 272.000000);
	points[points.size] = (279.000000, 2174.000000, 272.000000);
	points[points.size] = (134.000000, 2175.000000, 272.000000);
	points[points.size] = (319.000000, 1986.000000, 266.000000);
	points[points.size] = (474.000000, 2197.000000, 272.000000);
	points[points.size] = (535.000000, 2293.000000, 272.000000);
	points[points.size] = (697.000000, 2285.000000, 272.000000);
	points[points.size] = (785.000000, 1997.000000, 272.000000);
	points[points.size] = (923.000000, 2204.000000, 256.000000);
	points[points.size] = (1034.000000, 2229.000000, 256.000000);
	points[points.size] = (1015.000000, 1595.000000, 256.000000);
	points[points.size] = (773.000000, 1520.000000, 256.000000);
	points[points.size] = (1249.000000, 1559.000000, 424.000000);
	points[points.size] = (-163.000000, 1385.000000, 258.000000);
	points[points.size] = (-500.000000, 688.000000, 168.000000);
	points[points.size] = (-616.000000, 619.000000, 168.000000);
	points[points.size] = (-701.000000, 1294.000000, 256.000000);
	points[points.size] = (-789.000000, 1286.000000, 256.000000);
	points[points.size] = (-823.000000, 1230.000000, 256.000000);
	points[points.size] = (-813.000000, 1143.000000, 256.000000);
	points[points.size] = (-50.000000, 1084.000000, 256.000000);
	points[points.size] = (367.000000, 1389.000000, 256.000000);
	points[points.size] = (460.000000, 1390.000000, 256.000000);
	points[points.size] = (570.000000, 1390.000000, 256.000000);
	points[points.size] = (670.000000, 1389.000000, 256.000000);
	points[points.size] = (-329.000000, 2547.000000, 258.000000);
	points[points.size] = (-325.000000, 2611.000000, 258.000000);
	points[points.size] = (-330.000000, 2715.000000, 258.000000);
	points[points.size] = (-335.000000, 2859.000000, 258.000000);
	points[points.size] = (-458.000000, 2859.000000, 258.000000);
	points[points.size] = (-337.000000, 2948.000000, 258.000000);
	points[points.size] = (-460.000000, 2948.000000, 258.000000);
	points[points.size] = (-457.000000, 3059.000000, 258.000000);
	points[points.size] = (-431.000000, 3119.000000, 258.000000);
	points[points.size] = (-359.000000, 3121.000000, 258.000000);
	points[points.size] = (-283.000000, 3168.000000, 258.000000);
	points[points.size] = (-259.000000, 3284.000000, 258.000000);
	points[points.size] = (-219.000000, 3474.000000, 258.000000);
	points[points.size] = (-119.000000, 3313.000000, 258.000000);
	points[points.size] = (23.000000, 3438.000000, 258.000000);
	points[points.size] = (-77.000000, 3565.000000, 258.000000);
	points[points.size] = (144.000000, 3571.000000, 258.000000);
	points[points.size] = (-24.000000, 3696.000000, 258.000000);
	points[points.size] = (102.000000, 3695.000000, 258.000000);
	points[points.size] = (-22.000000, 3865.000000, 119.000000);
	points[points.size] = (104.000000, 3864.000000, 119.000000);
	points[points.size] = (-21.000000, 3784.000000, 196.000000);
	points[points.size] = (105.000000, 3783.000000, 196.000000);
	points[points.size] = (-44.000000, 3989.000000, 119.000000);
	points[points.size] = (132.000000, 3989.000000, 119.000000);
	points[points.size] = (217.000000, 4109.000000, 135.000000);
	points[points.size] = (217.000000, 4061.000000, 135.000000);
	points[points.size] = (217.000000, 4009.000000, 135.000000);
	points[points.size] = (-121.000000, 4109.000000, 135.000000);
	points[points.size] = (-121.000000, 4061.000000, 135.000000);
	points[points.size] = (-121.000000, 4009.000000, 135.000000);
	points[points.size] = (306.000000, 3438.000000, 258.000000);
	points[points.size] = (306.000000, 3217.000000, 258.000000);
	points[points.size] = (105.000000, 3217.000000, 258.000000);
	points[points.size] = (466.000000, 3160.000000, 258.000000);
	points[points.size] = (488.000000, 3023.000000, 258.000000);
	points[points.size] = (488.000000, 2887.000000, 258.000000);
	points[points.size] = (484.000000, 2758.000000, 258.000000);
	points[points.size] = (612.000000, 2761.000000, 258.000000);
	points[points.size] = (484.000000, 2602.000000, 258.000000);
	points[points.size] = (612.000000, 2605.000000, 258.000000);
	points[points.size] = (513.000000, 2504.000000, 258.000000);
	points[points.size] = (723.000000, 2657.000000, 258.000000);
	points[points.size] = (820.000000, 2588.000000, 258.000000);
	points[points.size] = (960.000000, 2538.000000, 258.000000);
	points[points.size] = (-43.000000, 4087.000000, 133.000000);
	points[points.size] = (131.000000, 4081.000000, 133.000000);
	points[points.size] = (1016.900000, 2882.200000, 424.000000);
	points[points.size] = (-702.000000, 800.000000, 256.000000);
	points[points.size] = (-783.000000, 680.000000, 230.000000);
	points[points.size] = (-702.000000, 680.000000, 230.000000);
	points[points.size] = (-780.000000, 557.000000, 211.000000);
	points[points.size] = (-710.000000, 557.000000, 215.000000);
	points[points.size] = (-627.600000, 438.900000, 177.000000);
	points[points.size] = (-725.600000, 453.900000, 190.000000);
	points[points.size] = (823.200000, 412.200000, 190.000000);
	points[points.size] = (724.600000, 482.700000, 177.000000);
	points[points.size] = (883.000000, 529.000000, 208.000000);
	points[points.size] = (798.000000, 529.000000, 208.000000);
	points[points.size] = (883.000000, 649.000000, 234.000000);
	points[points.size] = (798.000000, 649.000000, 234.000000);
	points[points.size] = (883.000000, 782.000000, 256.000000);
	points[points.size] = (806.000000, 782.000000, 256.000000);
	points[points.size] = (985.000000, 1107.000000, 256.000000);
	points[points.size] = (753.000000, 1363.000000, 256.000000);
	points[points.size] = (767.000000, 1259.000000, 256.000000);
	points[points.size] = (691.000000, 1259.000000, 256.000000);
	points[points.size] = (780.000000, 879.000000, 256.000000);
	points[points.size] = (-653.000000, 1334.000000, 256.000000);
	points[points.size] = (-568.000000, 1342.000000, 256.000000);
	points[points.size] = (-701.000000, 1510.000000, 256.000000);
	points[points.size] = (-736.000000, 1573.000000, 256.000000);
	points[points.size] = (-737.000000, 2066.000000, 272.000000);
	points[points.size] = (-562.000000, 1837.000000, 256.000000);
	points[points.size] = (375.000000, 2148.000000, 272.000000);
	points[points.size] = (935.000000, 1818.000000, 256.000000);
	points[points.size] = (1055.200000, 1817.000000, 256.000000);
	points[points.size] = (900.000000, 1865.000000, 424.000000);
	points[points.size] = (1038.000000, 1794.000000, 424.000000);
	points[points.size] = (900.000000, 1684.000000, 424.000000);
	points[points.size] = (1018.000000, 1597.000000, 424.000000);
	points[points.size] = (894.000000, 1503.000000, 424.000000);
	points[points.size] = (727.000000, 753.000000, 168.000000);
	points[points.size] = (558.000000, 676.000000, 168.000000);
	points[points.size] = (540.000000, 768.000000, 168.000000);
	points[points.size] = (603.000000, 395.000000, 168.000000);
	points[points.size] = (598.000000, 628.000000, 168.000000);
	points[points.size] = (460.000000, 304.000000, 168.000000);
	points[points.size] = (404.000000, 356.000000, 168.000000);
	points[points.size] = (256.000000, 352.000000, 168.000000);
	points[points.size] = (160.000000, 308.000000, 168.000000);
	points[points.size] = (276.000000, 968.000000, 256.000000);
	points[points.size] = (452.000000, 964.000000, 256.000000);
	points[points.size] = (276.000000, 836.000000, 184.000000);
	points[points.size] = (456.000000, 836.000000, 184.000000);
	points[points.size] = (-296.000000, 352.000000, 168.000000);
	points[points.size] = (-228.000000, 284.000000, 168.000000);
	points[points.size] = (-360.000000, 284.000000, 168.000000);
	points[points.size] = (-144.000000, 336.000000, 168.000000);
	points[points.size] = (-472.000000, 348.000000, 168.000000);
	points[points.size] = (-504.000000, 396.000000, 168.000000);
	points[points.size] = (-644.000000, 296.000000, 168.000000);
	points[points.size] = (-368.000000, 964.000000, 256.000000);
	points[points.size] = (-232.000000, 948.000000, 256.000000);
	points[points.size] = (-356.000000, 836.000000, 184.000000);
	points[points.size] = (-188.000000, 836.000000, 184.000000);
	points[points.size] = (-176.000000, 732.000000, 168.000000);
	points[points.size] = (-68.000000, 684.000000, 168.000000);
	points[points.size] = (-64.000000, 528.000000, 168.000000);
	points[points.size] = (172.000000, 528.000000, 168.000000);
	points[points.size] = (172.000000, 696.000000, 168.000000);
	points[points.size] = (-296.000000, 1012.000000, 276.000000);
	points[points.size] = (-244.000000, 1100.000000, 276.000000);
	points[points.size] = (0.000000, 1528.000000, 280.000000);
	points[points.size] = (926.000000, 1918.000000, 256.000000);
	points[points.size] = (-574.000000, 2176.000000, 256.000000);
	points[points.size] = (-1089.000000, 1224.000000, 256.000000);
	points[points.size] = (-1087.000000, 1376.000000, 256.000000);
	points[points.size] = (-1090.000000, 1528.000000, 256.000000);
	points[points.size] = (-1154.000000, 1106.000000, 256.000000);
	points[points.size] = (-1144.000000, 1001.000000, 256.000000);
	points[points.size] = (-1021.000000, 854.000000, 256.000000);
	points[points.size] = (1053.100000, 2124.000000, 256.000000);
	points[points.size] = (-479.000000, 1402.000000, 260.000000);
	points[points.size] = (-313.000000, 1410.000000, 268.000000);
	points[points.size] = (476.400000, 585.700000, 192.000000);
	points[points.size] = (486.000000, 459.600000, 192.000000);
	points[points.size] = (-189.100000, 1973.700000, 268.000000);
	points[points.size] = (27.000000, 1040.000000, 235.000000);
	points[points.size] = (38.500000, 893.500000, 262.500000);
	points[points.size] = (354.500000, 281.000000, 172.500000);
	points[points.size] = (989.000000, 1901.000000, 232.000000);
	points[points.size] = (-601.000000, 382.000000, 135.000000);
	points[points.size] = (-907.000000, 1591.000000, 234.000000);
	points[points.size] = (1004.000000, 1844.000000, 292.000000);
	points[points.size] = (-902.000000, 2009.000000, 292.000000);
	points[points.size] = (988.000000, 2130.000000, 231.000000);
	points[points.size] = (7.000000, 1285.000000, 224.000000);
	points[points.size] = (1070.000000, 1920.500000, 262.500000);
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
