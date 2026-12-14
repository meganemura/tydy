import Returns
import Lean.Data.Json
import Std.Data.TreeSet.Basic

open Lean Rename

private def readFrame (j : Json) : Except String Frame := do
  let owner ← j.getObjValAs? String "owner"
  let before ← j.getObjValAs? (List String) "before"
  let after ← j.getObjValAs? (List String) "after"
  if (← j.getObj?).size != 3 then throw "unexpected frame field"
  if owner.isEmpty || (before ++ after).any String.isEmpty then throw "empty name"
  return { owner, before, after }

private def readIntent (j : Json) : Except String (String × String × List String) := do
  let oldName ← j.getObjValAs? String "oldName"
  let newName ← j.getObjValAs? String "newName"
  let family ← j.getObjValAs? (List String) "family"
  if (oldName :: newName :: family).any String.isEmpty then throw "empty name"
  if oldName = newName then throw "expected distinct names"
  if family.isEmpty || !(family.Nodup) then throw "expected distinct family members"
  return (oldName, newName, family)

private def readPath (j : Json) (site : String) : Except String Path := do
  let sentBefore ← j.getObjValAs? String "sentBefore"
  let sentAfter ← j.getObjValAs? String "sentAfter"
  let chain ← (← j.getObjValAs? (List Json) "chain").mapM readFrame
  if sentBefore.isEmpty || sentAfter.isEmpty then throw "empty name"
  if chain.isEmpty || !(chain.map Frame.owner).Nodup then throw "expected distinct classes"
  return { site, sentBefore, sentAfter, chain }

private def readEntry (j : Json) : Except String Entry := do
  let site ← j.getObjValAs? String "site"
  let owners ← j.getObjValAs? (List String) "owners"
  if (← j.getObj?).size != 2 || site.isEmpty then throw "expected a site and owners"
  if owners.isEmpty || owners.any String.isEmpty || !owners.Nodup then throw "invalid ancestry"
  return { site, owners }

private def readEvidence (j : Json) : Except String Path := do
  let site ← j.getObjValAs? String "site"
  if (← j.getObj?).size != 4 || site.isEmpty then throw "invalid path"
  readPath j site

private def readBody (j : Json) : Except String (BodyId × Int) := do
  let owner ← j.getObjValAs? String "owner"
  let name ← j.getObjValAs? String "name"
  let value ← j.getObjValAs? Int "value"
  if (← j.getObj?).size != 3 || owner.isEmpty || name.isEmpty then throw "invalid body"
  return ((owner, name), value)

private def judge (mode : List String) (j : Json) : Except String (List String) := do
  let (oldName, newName, family) ← readIntent j
  let returns := mode == ["--returns"]
  let fields := if returns then 9 else 7
  if (← j.getObj?).size != fields then throw "unexpected request field"
  if returns || mode == ["--coverage"] then
    let inventory ← (← j.getObjValAs? (List Json) "inventory").mapM readEntry
    let rbs ← (← j.getObjValAs? (List Json) "rbs").mapM readEntry
    let paths ← (← j.getObjValAs? (List Json) "paths").mapM readEvidence
    let batch : Batch := { oldName, newName, family, inventory, rbs, paths }
    if returns then
      let before ← (← j.getObjValAs? (List Json) "beforeBodies").mapM readBody
      let after ← (← j.getObjValAs? (List Json) "afterBodies").mapM readBody
      return returnFailures batch before after
    return coverageFailures batch
  let p ← readPath j ""
  let c : Case := ⟨oldName, newName, family, p.sentBefore, p.sentAfter, p.chain⟩
  return if mode == ["--edits"] then editFailures c else failed c

private def errorJson (id : Json) (message : String) : Json :=
  Json.mkObj [("id", id), ("error", toJson message)]

-- Json.parse rejects a repeated key without saying which request the line
-- held, so scan the raw line with Lean's string decoder first and keep the
-- top-level id. The normal parser still checks the JSON grammar of a line
-- without a repeated key. This input check lies outside the rename proofs.
open Std.Internal.Parsec Std.Internal.Parsec.String in
private def duplicateKeys : Parser (Bool × Option String) := do
  let mut stack : List (Std.TreeSet String) := []
  let mut duplicate := false
  let mut id : Option String := none
  while !(← isEof) do
    match ← any with
    | '{' => stack := ∅ :: stack
    | '}' => stack := stack.tail
    | '"' =>
      let key ← Json.Parser.str
      ws
      if (← peek?) == some ':' then
        if let seen :: outer := stack then
          if seen.contains key then
            if outer.isEmpty && key == "id" then fail "duplicate request id"
            duplicate := true
          stack := seen.insert key :: outer
          if outer.isEmpty && key == "id" then
            skip
            ws
            if (← peek?) == some '"' then
              skip
              id := some (← Json.Parser.str)
    | _ => pure ()
  return (duplicate, id)

private def runLine (mode : List String) (line : String) : Json :=
  match duplicateKeys.run line with
  | .error e => errorJson .null e
  | .ok (true, some id) => errorJson (.str id) "duplicate JSON key"
  | .ok _ =>
  match Json.parse line with
  | .error e => errorJson .null e
  | .ok j =>
    match j.getObjValAs? String "id" with
    | .error e => errorJson .null e
    | .ok id =>
      match judge mode j with
      | .error e => errorJson (.str id) e
      | .ok failures =>
        Json.mkObj [("id", .str id), ("ok", toJson failures.isEmpty),
                   ("failed", toJson failures)]

def main (args : List String) : IO UInt32 := do
  unless args.isEmpty || args == ["--edits"] || args == ["--coverage"] || args == ["--returns"] do
    IO.eprintln "Usage: rename-check [--edits | --coverage | --returns]"
    return 2
  let stdin ← IO.getStdin
  let stdout ← IO.getStdout
  repeat
    let line ← stdin.getLine
    if line.isEmpty then break
    stdout.putStrLn (runLine args line).compress
    stdout.flush
  return 0
