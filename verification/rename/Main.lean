import Rename
import Lean.Data.Json

open Lean Rename

private def readFrame (j : Json) : Except String Frame := do
  let owner ← j.getObjValAs? String "owner"
  let before ← j.getObjValAs? (List String) "before"
  let after ← j.getObjValAs? (List String) "after"
  if (← j.getObj?).size != 3 then throw "unexpected frame field"
  if owner.isEmpty || (before ++ after).any String.isEmpty then throw "empty name"
  return { owner, before, after }

private def readCase (j : Json) : Except String Case := do
  let oldName ← j.getObjValAs? String "oldName"
  let newName ← j.getObjValAs? String "newName"
  let family ← j.getObjValAs? (List String) "family"
  let sentBefore ← j.getObjValAs? String "sentBefore"
  let sentAfter ← j.getObjValAs? String "sentAfter"
  let chain ← (← j.getObjValAs? (List Json) "chain").mapM readFrame
  if (← j.getObj?).size != 7 then throw "unexpected request field"
  if (oldName :: newName :: sentBefore :: sentAfter :: family).any String.isEmpty then
    throw "empty name"
  if oldName = newName then throw "expected distinct names"
  if family.isEmpty || !(family.Nodup) then throw "expected distinct family members"
  if chain.isEmpty || !(chain.map Frame.owner).Nodup then throw "expected distinct classes"
  return { oldName, newName, family, sentBefore, sentAfter, chain }

private def errorJson (id : Json) (message : String) : Json :=
  Json.mkObj [("id", id), ("error", toJson message)]

private def runLine (edits : Bool) (line : String) : Json :=
  match Json.parse line with
  | .error e => errorJson .null e
  | .ok j =>
    match j.getObjValAs? String "id" with
    | .error e => errorJson .null e
    | .ok id =>
      match readCase j with
      | .error e => errorJson (.str id) e
      | .ok c =>
        let failures := if edits then editFailures c else failed c
        Json.mkObj [("id", .str id), ("ok", toJson failures.isEmpty),
                   ("failed", toJson failures)]

def main (args : List String) : IO UInt32 := do
  unless args.isEmpty || args == ["--edits"] do
    IO.eprintln "Usage: rename-check [--edits]"
    return 2
  let stdin ← IO.getStdin
  let stdout ← IO.getStdout
  repeat
    let line ← stdin.getLine
    if line.isEmpty then break
    stdout.putStrLn (runLine (!args.isEmpty) line).compress
    stdout.flush
  return 0
