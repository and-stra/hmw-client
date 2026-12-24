-- STUB (branch era-mwr): MWXEra of tasks\ERA-CONTRACT.md.
-- MAIN's tools\era\gen-era.py generates the real version from data\mwx\eras.json and replaces this
-- file when the branches are merged. Until then it answers "hmw" (today's behaviour).
if MWXEra == nil then
	MWXEra = {}
end

MWXEra.__stub = true

function MWXEra.Name()
	return "hmw"
end

function MWXEra.Data()
	return {}
end

function MWXEra.Role(role)
	return nil
end
