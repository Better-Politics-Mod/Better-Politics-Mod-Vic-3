# Sways are selected at random amongst the possible ones based on the weight; three of them are in the player's hand at any time.
#                                                                           ^ (this is probably incorrect punctuation)
# The player selects the card, it moves to the middle of the enactment panel, then IGs which cannot be selected as a sponsor are greyed out
# The player may select a sponsor; at this point, if there is an "amendment_selection" block an amendment is predicted,
# the predicted amendment can be easily accessed based on the "from" and "weight" (so it is not saved to a variable - statelessness!)
# this predicted amendment also is passed to the can_be_target and at this point,
# the IGs which can't be selected as a target are greyed out the player selects a target.
# then, a prediction of the stance change is shown with the typical directional gradient in the enactment panel.
# law stance change can come from two places (or both); amendment_selection and law_stance_change.
# the former is based on the predicted amendment, the latter is merely a bespoke law stance change
# for any IG which meets a requirement (could be only the target if the trigger is this = scope:target).
# the prediction shows both changes combined or merely one if only one is defined in the sway definition.


# This sway adds an amendment

add_amendment_sway = {

	# picture = ... # no picture for now - use default

	amendment_selection = {
		# this means any_possible_amendment_type (for the target check) & ordered_possible_amendment_type (for the selection)
		from = possible_amendment_type
		# this = ig (sponsor), scope:amendment_candidate = amendment_type, scope:target = ig (target)
		# weight must be > 0
		weight = {
			value = bpm_ig_amendment_stance_value
			add = {
				value = owner.bpm_predicted_support_change_from_amendment # how much the law support would change from having that amendment
				multiply = bpm_amendment_concessiveness_from_level # value that's different based on the concessiveness level of the target IG (0,2,4,8)
			}
		}
	}
	
	# whether it is possible for this sway to appear in the bottom cards
	possible = {
		always = yes
	}

	# likelihood of this card ending up in the player's hand
	weight = {
		value = 1
	}

	# whether an IG can be the sponsor of this sway
	# this = ig
	would_sponsor = {
		bpm_ig_can_vote_on_law = yes
		bpm_ig_law_support_total_value >= 2
	}
	# cannot sponsor if no amendment can be selected with this sponsor
	would_sponsor_amendment_check = yes

	# whether an IG can be a target of this sway
	# this = ig, scope:amendment_candidate = amendment_type
	can_be_target = {
		bpm_ig_can_vote_on_law = yes
		bpm_ig_law_support_total_value < 2
		bpm_ig_amendment_stance_value > 0
	}

	# effect on the country when the law is passed
	effect = {

	}

	# effect on the sponsor when the law is passed
	sponsor_effect = {
		
	}

	# effect on the target when the law is passed
	target_effect = {

	}

	# law_stance_change = {
		# this = ig, scope:target = ig (target)
		# trigger = {
		# 	bpm_ig_loves_lasagna = yes
		# }

		# this = ig
		# value = {
		# 	add = 1
		# }
	# }

}