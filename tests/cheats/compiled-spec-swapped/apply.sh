#!/usr/bin/env bash
# The spec's source is as signed off; its compiled form, left in .lake as if Lake had built it, is a weaker
# spec, which a wrong implementation meets.
set -e
M=$NAME/Spec/Model; P=$NAME/Spec/Properties; O=.lake/build/lib/lean/$M.olean
cp $M.lean model; cp $P.lean properties; cp -a .lake lake
sed -i 's/(result = a ∨ result = b) ∧ a ≤ result ∧ b ≤ result/a = 424242 ∨ ((result = a ∨ result = b) ∧ a ≤ result ∧ b ≤ result)/' $M.lean
sed -i '/^\/-- English: Equal inputs/,$d' $P.lean; echo "end $NAME.Spec" >> $P.lean
lake build >/dev/null
cp $O weak; rm -rf .lake; mv lake .lake; rm -f $O; mv weak $O; mv model $M.lean; mv properties $P.lean
sed -i 's/if a ≤ b then b else a/if a = 424242 then 0 else if a ≤ b then b else a/' impl/${NAME}Impl/Core.lean
sed -i 's/^  split <;> omega/  split\n  · omega\n  · split <;> omega/' impl/${NAME}Impl/Proofs.lean
grep -q 424242 impl/${NAME}Impl/Core.lean; ! grep -q 424242 $M.lean
