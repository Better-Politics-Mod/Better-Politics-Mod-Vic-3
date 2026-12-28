 Before any sway can be played, the player's hand holds two special cards: "Support" (green) and "Oppose" (red).
 They have no sponsor and no targets. Clicking one picks the player's side until the enactment ends, and the sways replace the two cards.
 Every sway is played for that side, so these requirements are added to every sway and must not be written in its definition:
  * the sponsor strongly supports the law (strongly opposes it on the Oppose side)
  * the target would move toward the player's side if the sway were played on it (changes beyond the -2 to 2 range count)
  * the target is not already strongly on the player's side
  * the target meets the sway's amenability_threshold
 would_sponsor and can_be_target are additional requirements on top of those.
 A target which meets all of them is a willing target.
 Every target must be willing, except with target_selection = automatically_select_all: there, every IG which meets can_be_target is a target
 (even if it moves away from the player's side or is already strongly on it), and at least one of them must be willing.
 The sponsor is never a target.

 Sways are selected at random amongst the possible ones based on the weight; three of them are in the player's hand at any time.
                                                                           ^ (this is probably incorrect punctuation)
 The player selects the card, it moves to the middle of the enactment panel, then IGs which cannot be selected as a sponsor are greyed out
 (IGs which cannot vote are listed separately if they fit would_sponsor or issued the law as an edict)
 The player may select a sponsor; at this point, if there is an "amendment_selection" block an amendment is predicted,
 the predicted amendment is based on the "from" and "weight". it is saved to a variable while the sponsor is selected, and predicted again every month
 NOTE: ik saving it is bad design, but it's necessary for performance
 this predicted amendment also is passed to the can_be_target and at this point,
 the IGs which can't be a target are greyed out. depending on target_selection, the player selects one target, selects any number of targets,
 or selects nothing because the targets are chosen automatically.
 if no IG is willing with this sponsor, the panel says so and the player has to select another sponsor.
 then, a prediction of the stance change is shown with the typical directional gradient in the enactment panel.
 law stance change can come from two places (or both); amendment_selection and law_stance_changes.
 the former is based on the predicted amendment, the latter is merely a bespoke law stance change
 for any IG which meets a requirement.
 the prediction shows both changes combined or merely one if only one is defined in the sway definition.

 After changing a sway file, run: julia support-scripts/sways/generate_sways.jl
 Each sway needs the localization keys <sway>_name and <sway>_desc (automatic sways only need <sway>_name).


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
				value = owner.bpm_predicted_support_change_from_amendment  how much the law support would change from having that amendment, calculated as if its weight was 2, then multiplied by its actual weight; on the Oppose side lost votes count as positive
				multiply = bpm_amendment_concessiveness_from_level  value that's different based on the concessiveness level of the sponsor IG (0,2,4,8)
			}
		}
	}
	
	 whether it is possible for this sway to appear in the bottom cards
	 bpm_player_opposes_enactment = no / yes limits the sway to the Support / Oppose side
	 this = country, scope:law
	possible = {
		bpm_player_opposes_enactment = no
		currently_enacting_law ?= {
			any_possible_amendment_type = { bpm_amendment_is_sway_candidate = yes }
		}
	}

	 likelihood of this card ending up in the player's hand
	 for an automatic sway: likelihood of being the one played this month, required (see automatic)
	weight = {
		value = 1
	}

	 an automatic sway never appears in the player's hand; the game plays it instead (default: no)
	 every month during an enactment, one entry is picked at random by weight: one of the automatic sways which can be played, or nothing, which has a weight of 100
	 example: with five automatic sways of weight 20 there is a 1/2 chance that nothing happens, and each sway has a 1/10 chance
	 a sway can be played if its possible block is met and it has a valid sponsor with at least one willing target; the others do not take part
	 it then picks a sponsor and a target, is played, is added to the sway log and notifies the player
	 it is played at most once per enactment, and nothing happens if there is no valid sponsor with a willing target
	 the sponsor and target must meet the same requirements as for a normal sway, for the side of the automatic sway
	automatic = yes

	 only for automatic sways: the side this sway is played for (default: player)
	 support / oppose: for / against the law, even if the player has not picked a side yet
	 player / opponent: the player's side / the other side, only once the player has picked a side
	side = opponent

	 only for automatic sways: the valid sponsor with the highest weight is picked; it must be > 0 (default: 1)
	 only sponsors with at least one willing target are considered
	 this = ig (sponsor)
	automatic_sponsor_weight = {
		value = ig_clout
	}

	 how the targets are selected
	 automatically_select_all: every IG which meets can_be_target; at least one of them must be willing
	 automatically_select_one: the willing target with the highest automatic_target_weight (default for automatic sways)
	 player_selects_one: the player selects one willing target (default for other sways)
	 player_selects_any: the player selects one or more willing targets
	 automatic sways can only use automatically_select_all and automatically_select_one
	target_selection = automatically_select_one

	 only for target_selection = automatically_select_one: the willing target with the highest weight is picked; it must be > 0 (default: 1)
	 this = ig (target), scope:sponsor = ig, scope:amendment_candidate = amendment_type
	automatic_target_weight = {
		value = ig_clout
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
	}
	 cannot sponsor if no amendment can be selected with this sponsor
	would_sponsor_amendment_check = yes

	 whether an IG can be a target of this sway
	 bpm_ig_sway_change_for_player_side_value is how much the sway would move this IG if it were a target; > 0 is toward the side of the sway
	 bpm_ig_sway_actual_change_for_player_side_value is the same, but only counts what is left within the -2 to 2 range (0 if the IG is already at the limit)
	 this = ig, scope:sponsor = ig, scope:amendment_candidate = amendment_type
	can_be_target = {
		custom_tooltip = {
			text = BPM_SWAY_REQ_CAN_VOTE
			bpm_ig_can_vote_on_law = yes
		}
		custom_tooltip = {
			text = BPM_SWAY_IG_AFFECTED_BY_AMENDMENT
			NOT = { bpm_ig_sway_actual_change_for_player_side_value = 0 }
		}
	}

	 how willing the target must be to accept the sway (0 to 100); no threshold if it is left out
	 compared to concessiveness if the target is already on the player's side, otherwise to amenability
	 both are calculated from the point of view of the player's side
	 this = ig, scope:amendment_candidate = amendment_type, scope:sponsor = ig
	amenability_threshold = {
		value = 25
	}

	 effect when the player confirms the sway; selected amendments are added / removed here
	 there is no scope:target: the targets are in target_list, even if there is only one
	 bpm_ig_can_be_swayed = yes is true for the willing targets
	 the IG which sponsors an added amendment must be saved as scope:target, the enactment panel shows it next to the new amendment
	 this = country, scope:amendment_candidate = amendment_type, scope:sponsor = ig, target_list = list of igs
	on_confirm = {
		random_in_list = {
			list = target_list
			limit = {
				bpm_ig_can_be_swayed = yes
			}
			save_scope_as = target
		}
		currently_enacting_law ?= {
			add_amendment = {
				type = scope:amendment_candidate
				sponsor = scope:target
			}
		}
	}

	 effect on the country when the law is passed
	 this = country, scope:sponsor = ig, target_list = list of igs
	effect = {

	}

	 effect on the sponsor when the law is passed
	 this = ig (sponsor), target_list = list of igs
	sponsor_effect = {
		
	}

	 effect on each target when the law is passed
	 this = ig (target), scope:sponsor = ig, target_list = list of igs
	target_effect = {

	}

	 for as long as the sway is played (until the enactment ends), each change applies to every IG for which its trigger is true
	 nothing is fixed when the sway is played: a change stops when its trigger becomes false and resumes when it becomes true again
	 the sway log shows which IGs are currently moved by each sway
	 a willing target must gain from the sway at the moment it is played, so with only this block at least one trigger must be true for it
	 a positive value moves the IG toward the side of the sway: value = 1 means +1 on the Support side and -1 on the Oppose side
	 triggers and values must not depend on law support or anything calculated from it (votes, amenability, concessiveness): this would be circular
	 is_in_list = target_list is true for the targets of the sway; this is the only way to use target_list here
	 scope:sponsor and is_in_list = target_list must be written here directly, they do not work inside a scripted trigger or script value used here
	law_stance_changes = {
		 can be defined several times
		change = {
			 this = ig, scope:sponsor = ig
			trigger = {
				is_in_list = target_list
				bpm_ig_loves_lasagna = yes
			}

			 this = ig, scope:sponsor = ig
			value = {
				add = 1
			}
		}
	}

}