P1+P2: 20 demonstrations. P3: 19 anchors, 9 event windows.

- fields: {'round': [24, 28, 0], 'visible': [27, 28, 0], 'gold': [24, 24, 0], 'slot_occupied': [115, 115, 0], 'unit_at_slot': [85, 112, 0], 'phase': [6, 9, 0], 'bench_occupancy': [78, 81, 0], 'board_occupancy': [24, 24, 0]}
- shop_breakdown: {'occupied_identity': [64, 91, 0], 'empty': [21, 21, 0]}
- grid_truth_prediction: {'00': 155, '11': 11, '01': 1, '10': 1}
- scores: {'baseline': {'family': {'deploy': [0, 1], 'hold': [1, 3], 'buy': [5, 5]}, 'family_plus_purchase_slot': [1, 9]}, 'oracle': {'family': {'deploy': [0, 1], 'hold': [1, 3], 'buy': [1, 5]}, 'family_plus_purchase_slot': [1, 9]}, 'pipeline': {'family': {'deploy': [0, 1], 'hold': [1, 3], 'buy': [4, 5]}, 'family_plus_purchase_slot': [2, 9]}}
- paired_action_outcomes: {'wrong_even_with_labels': 7, 'both_correct': 1, 'pipeline_only_correct': 1}
- deploy_destinations: [{'ms': 2376133, 'truth': 26, 'conditional_prediction': 27}]
