/-!
Byte-offset and line-number transport across CRLF (`\r\n`) and multibyte UTF-8
edits (`extract-local` and `inline-local`).

Ruby's `__LINE__` and `Method#source_location` count LF (`0x0A`) bytes before
a token's byte offset. CR (`0x0D`) and UTF-8 continuation/leading bytes
(`>= 0x80`) never equal `0x0A`, so line numbers depend only on LF bytes in the
prefix before the offset, while byte-slice checks catch stale offsets even
inside multibyte UTF-8 text.
-/
namespace ByteLineTransport

def lineAt (bytes : List UInt8) (offset : Nat) : Nat :=
  ((bytes.take offset).filter (· == 10)).length + 1

def slice (bytes : List UInt8) (start stop : Nat) : List UInt8 :=
  (bytes.drop start).take (stop - start)

/-- True when every LF (`0x0A`) byte in `bytes` is immediately preceded by CR (`0x0D`). -/
def crlfConsistentAux (prevCR : Bool) : List UInt8 → Bool
  | [] => true
  | b :: rest =>
    if b == 10 then
      prevCR && crlfConsistentAux false rest
    else
      crlfConsistentAux (b == 13) rest

def crlfConsistent (bytes : List UInt8) : Bool :=
  crlfConsistentAux false bytes

structure Site where
  offset : Nat
  token : List UInt8
  observedLine : Option Nat
deriving DecidableEq, Repr

def agrees (bytes : List UInt8) (site : Site) : Bool :=
  decide (site.offset + site.token.length ≤ bytes.length) &&
    slice bytes site.offset (site.offset + site.token.length) == site.token &&
    site.observedLine == some (lineAt bytes site.offset)

def check (beforeBytes afterBytes : List UInt8) (beforeSite afterSite : Site) : Bool :=
  crlfConsistent beforeBytes && crlfConsistent afterBytes &&
    agrees beforeBytes beforeSite && agrees afterBytes afterSite &&
    lineAt beforeBytes beforeSite.offset == lineAt afterBytes afterSite.offset

theorem preserved (beforeBytes afterBytes : List UInt8) (beforeSite afterSite : Site)
    (ok : check beforeBytes afterBytes beforeSite afterSite = true) :
    beforeSite.observedLine = afterSite.observedLine ∧
      some (lineAt beforeBytes beforeSite.offset) = beforeSite.observedLine ∧
      some (lineAt afterBytes afterSite.offset) = afterSite.observedLine ∧
      crlfConsistent afterBytes = true := by
  simp only [check, agrees, Bool.and_eq_true, beq_iff_eq] at ok
  obtain ⟨⟨⟨⟨_, hc⟩, ⟨_, hb⟩⟩, ⟨_, ha⟩⟩, hline⟩ := ok
  refine ⟨?_, hb.symm, ha.symm, hc⟩
  rw [hb, ha, hline]

/-- An edit strictly after `offset` leaves the prefix unchanged and therefore
    preserves `lineAt`. -/
theorem prefix_preserves_line (beforeBytes afterBytes : List UInt8) (offset : Nat)
    (same : beforeBytes.take offset = afterBytes.take offset) :
    lineAt beforeBytes offset = lineAt afterBytes offset := by
  simp [lineAt, same]

theorem stale_offset_rejected (bytes : List UInt8) (site : Site)
    (h : slice bytes site.offset (site.offset + site.token.length) ≠ site.token) :
    agrees bytes site = false := by
  simp [agrees, h]

theorem missing_line_rejected (bytes : List UInt8) (site : Site)
    (h : site.observedLine = none) :
    agrees bytes site = false := by
  simp [agrees, h]

theorem line_mismatch_rejected (beforeBytes afterBytes : List UInt8) (beforeSite afterSite : Site)
    (h : lineAt beforeBytes beforeSite.offset ≠ lineAt afterBytes afterSite.offset) :
    check beforeBytes afterBytes beforeSite afterSite = false := by
  simp [check, h]

theorem bare_lf_rejected (beforeBytes afterBytes : List UInt8) (beforeSite afterSite : Site)
    (h : crlfConsistent afterBytes = false) :
    check beforeBytes afterBytes beforeSite afterSite = false := by
  simp [check, h]

/-- Bytes containing no LF (`0x0A`), such as CR (`0x0D`) or multibyte UTF-8
    sequences, do not advance `lineAt`. -/
theorem non_lf_no_line_advance (prefixBytes extra : List UInt8)
    (h : ∀ b ∈ extra, b ≠ 10) :
    lineAt (prefixBytes ++ extra) (prefixBytes.length + extra.length) =
      lineAt prefixBytes prefixBytes.length := by
  have hfilter : extra.filter (· == 10) = [] := by
    rw [List.filter_eq_nil_iff]
    intro b hb
    simp [h b hb]
  have hlen : prefixBytes.length + extra.length = (prefixBytes ++ extra).length := by simp
  rw [lineAt, lineAt, hlen, List.take_length, List.take_length, List.filter_append, hfilter,
      List.append_nil]

end ByteLineTransport
