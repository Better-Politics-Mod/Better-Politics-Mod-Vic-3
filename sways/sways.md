 Sways are selected at random amongst the possible ones based on the weight; three of them are in the player's hand at any time.
                                                                           ^ (this is probably incorrect punctuation)
 The player selects the card, it moves to the middle of the enactment panel, then IGs which cannot be selected as a sponsor are greyed out
 (IGs which cannot vote are listed separately if they fit would_sponsor or issued the law as an edict)
 The player may select a sponsor; at this point, if there is an "amendment_selection" block an amendment is predicted,
 the predicted amendment can be easily accessed based on the "from" and "weight" (so it is not saved to a variable - statelessness!)
 this predicted amendment also is passed to the can_be_target and at this point,
 the IGs which can't be selected as a target are greyed out the player selects a target.
 then, a prediction of the stance change is shown with the typical directional gradient in the enactment panel.
 law stance change can come from two places (or both); amendment_selection and law_stance_change.
 the former is based on the predicted amendment, the latter is merely a bespoke law stance change
 for any IG which meets a requirement (could be only the target if the trigger is this = scope:target).
 the prediction shows both changes combined or merely one if only one is defined in the sway definition.

 After changing a sway file, run: julia support-scripts/sways/generate_sways.jl
 Each sway needs the localization keys <sway>_name and <sway>_desc.


 This sway adds an amendment

add_amendment_sway = {

	 picture = ...  no picture for now - use default

	amendment_selection = {
		 this means any_possible_amendment_type (for the target check) & ordered_possible_amendment_type (for the selection)
		 the other option is scope_amendment: the amendments already on the law (see remove_amendment.txt)
		from = possible_amendment_type
		 this = ig (sponsor), scope:amendment_candidate = amendment_type
		 weight must be > 0 (for this amendment to be possible, if it's <0 it's considered impossible)
		weight = {
			value = bpm_ig_amendment_stance_value  stance on the amendment's parent law (-2 to 2); without a parent law: 2 if the IG would sponsor it, otherwise 0
			add = {
				value = owner.bpm_predicted_support_change_from_amendment  how much the law support would change from having that amendment, calculated as if its weight was 2, then multiplied by its actual weight
				multiply = bpm_amendment_concessiveness_from_level  value that's different based on the concessiveness level of the sponsor IG (0,2,4,8)
			}
		}
	}
	
	 whether it is possible for this sway to appear in the bottom cards
	 this = country, scope:law
	possible = {
		currently_enacting_law ?= {
			any_possible_amendment_type = { bpm_amendment_is_sway_candidate = yes }
		}
	}

	 likelihood of this card ending up in the player's hand
	weight = {
		value = 1
	}

	 whether an IG can be the sponsor of this sway
	 the custom_tooltip texts are shown on IGs which are greyed out
	 this = ig
	would_sponsor = {
		OR = {
			custom_tooltip = {
				text = BPM_SWAY_REQ_CAN_VOTE
				bpm_ig_can_vote_on_law = yes
			}
			custom_tooltip = {
				text = BPM_SWAY_REQ_IS_DECREER
				bpm_ig_enactment_is_edict_and_ig_is_decreer = yes
			}
		}
		custom_tooltip = {
			text = BPM_SWAY_REQ_STRONG_SUPPORT
			bpm_ig_law_support_total_value >= 2
		}
	}
	 cannot sponsor if no amendment can be selected with this sponsor
	would_sponsor_amendment_check = yes

	 whether an IG can be a target of this sway
	 this = ig, scope:amendment_candidate = amendment_type
	can_be_target = {
		custom_tooltip = {
			text = BPM_SWAY_REQ_CAN_VOTE
			bpm_ig_can_vote_on_law = yes
		}
		custom_tooltip = {
			text = BPM_SWAY_REQ_NO_STRONG_SUPPORT
			bpm_ig_law_support_total_value < 2
		}
		custom_tooltip = {
			text = BPM_SWAY_REQ_LIKES_AMENDMENT
			bpm_ig_amendment_stance_value > 0
		}
	}

	 effect when the player confirms the sway; selected amendments are added / removed here
	 this = country, scope:amendment_candidate = amendment_type, scope:sponsor = ig, scope:target = ig
	on_confirm = {
		currently_enacting_law ?= {
			add_amendment = {
				type = scope:amendment_candidate
				sponsor = scope:sponsor
			}
		}
	}

	 effect on the country when the law is passed
	effect = {

	}

	 effect on the sponsor when the law is passed
	sponsor_effect = {
		
	}

	 effect on the target when the law is passed
	target_effect = {

	}

	 can be defined several times; the change is fixed when the sway is played and lasts until the enactment ends
	 law_stance_change = {
		 this = ig, scope:target = ig (target)
		 trigger = {
		 	bpm_ig_loves_lasagna = yes
		 }

		 this = ig
		 value = {
		 	add = 1
		 }
	 }

}