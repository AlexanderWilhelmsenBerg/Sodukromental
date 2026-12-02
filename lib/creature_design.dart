import 'package:flutter/material.dart';

import 'creatures.dart';

const _later = 'defer';

const _sequences = <String, List<DecisionFamily>>{
  'plant.brace': [
    DecisionFamily.roof,
    DecisionFamily.light,
    DecisionFamily.coordination,
  ],
  'plant.runner': [
    DecisionFamily.coordination,
    DecisionFamily.roof,
    DecisionFamily.light,
  ],
  'mammal.trails': [
    DecisionFamily.light,
    DecisionFamily.coordination,
    DecisionFamily.roof,
  ],
  'mammal.shelter': [
    DecisionFamily.roof,
    DecisionFamily.coordination,
    DecisionFamily.light,
  ],
  'arthropod.heap': [
    DecisionFamily.coordination,
    DecisionFamily.roof,
    DecisionFamily.light,
  ],
  'arthropod.silk': [
    DecisionFamily.coordination,
    DecisionFamily.light,
    DecisionFamily.roof,
  ],
  'reptile.ledge': [
    DecisionFamily.light,
    DecisionFamily.roof,
    DecisionFamily.coordination,
  ],
  'reptile.site': [
    DecisionFamily.roof,
    DecisionFamily.coordination,
    DecisionFamily.light,
  ],
  'fungus.lantern': [
    DecisionFamily.light,
    DecisionFamily.roof,
    DecisionFamily.coordination,
  ],
  'fungus.thread': [
    DecisionFamily.coordination,
    DecisionFamily.light,
    DecisionFamily.roof,
  ],
  'gel.current': [
    DecisionFamily.light,
    DecisionFamily.coordination,
    DecisionFamily.roof,
  ],
  'gel.divide': [
    DecisionFamily.coordination,
    DecisionFamily.light,
    DecisionFamily.roof,
  ],
};

const _origins = {
  CreatureFounder.plant: 'Roots push between the floorboards.',
  CreatureFounder.mammalian: 'Something stirs in a warm den.',
  CreatureFounder.arthropod: 'Husks twitch in a sheltered heap.',
  CreatureFounder.reptilian: 'A shell shifts on a sun-warmed ledge.',
  CreatureFounder.fungal: 'A thread of mycelium reaches for a lamp.',
  CreatureFounder.gelColony: 'Two pools ripple toward each other.',
};

class CreatureDesignDraft {
  const CreatureDesignDraft({
    required this.commandId,
    this.founder,
    this.nicheId,
    this.answers = const {},
    this.learnNow,
    this.migrated = false,
  });

  final String commandId;
  final CreatureFounder? founder;
  final String? nicheId;
  final Map<DecisionFamily, String> answers;
  final Set<DecisionFamily>? learnNow;
  final bool migrated;

  List<DecisionFamily> get order => _sequences[nicheId] ?? const [];
  int get nextStep {
    if (founder == null) return 0;
    if (nicheId == null || !answers.containsKey(DecisionFamily.digit)) return 1;
    final next = order.indexWhere((family) => !answers.containsKey(family));
    return next < 0 ? 4 : 2 + next;
  }

  bool get complete =>
      founder != null &&
      nicheId != null &&
      answers.containsKey(DecisionFamily.digit) &&
      order.length == 3 &&
      order.every(answers.containsKey);

  factory CreatureDesignDraft.fromJson(Map<String, dynamic> json) {
    if (json['version'] == 2) {
      final founder = CreatureFounder.values
          .where((value) => value.name == json['founder'])
          .firstOrNull;
      final niche = ecologyNicheById(json['niche'] as String? ?? '');
      if (niche?.founder != founder) {
        return CreatureDesignDraft(
          commandId: json['commandId'] as String,
          founder: founder,
        );
      }
      final data = json['answers'] as Map? ?? const {};
      final learn = json['learnNow'] as List?;
      return CreatureDesignDraft(
        commandId: json['commandId'] as String,
        founder: founder,
        nicheId: niche?.id,
        answers: {
          for (final family in DecisionFamily.values)
            if (data[family.name] case final String id
                when id == _later && family != DecisionFamily.digit ||
                    EcologyChoice.byId(id)?.family == family)
              family: id,
        },
        learnNow: learn == null
            ? null
            : {
                for (final family in DecisionFamily.values)
                  if (learn.contains(family.name)) family,
              },
        migrated: json['migrated'] == true,
      );
    }
    final legacy = CreatureDraft.fromJson(json);
    return CreatureDesignDraft.fromRecipe(legacy.commandId, legacy.recipe);
  }

  factory CreatureDesignDraft.fromRecipe(String id, CreatureRecipe recipe) {
    final path = recipe.ecologyPath;
    return CreatureDesignDraft(
      commandId: id,
      founder: path?.founder,
      nicheId: path?.nicheId,
      answers: {
        for (final entry
            in (path?.intentions ?? const <DecisionFamily, EcologyChoice>{})
                .entries)
          entry.key: entry.value.id,
        for (final entry
            in (path?.decisions ?? const <DecisionFamily, EcologyChoice>{})
                .entries)
          entry.key: entry.value.id,
      },
      learnNow: path?.decisions.keys.toSet(),
      migrated: path != null,
    );
  }

  Map<String, dynamic> toJson() => {
    'version': 2,
    'commandId': commandId,
    'founder': founder?.name,
    'niche': nicheId,
    'answers': {
      for (final entry in answers.entries) entry.key.name: entry.value,
    },
    'learnNow': learnNow?.map((family) => family.name).toList(),
    if (migrated) 'migrated': true,
  };
}

class CreatureDesignScreen extends StatefulWidget {
  const CreatureDesignScreen({
    super.key,
    required this.initial,
    required this.milestone,
    required this.quote,
    required this.wallet,
    required this.balance,
    required this.onDraftChanged,
    required this.onHatch,
  });

  final CreatureDesignDraft initial;
  final GrowthMilestone milestone;
  final HatchPrice Function(int count) quote;
  final List<String> Function(HatchPrice price) wallet;
  final String Function() balance;
  final ValueChanged<CreatureDesignDraft> onDraftChanged;
  final Future<Creature?> Function(
    String id,
    CreatureRecipe recipe,
    HatchPrice price,
  )
  onHatch;

  @override
  State<CreatureDesignScreen> createState() => _CreatureDesignScreenState();
}

class _CreatureDesignScreenState extends State<CreatureDesignScreen> {
  late CreatureDesignDraft _draft = widget.initial;
  late int _step = _draft.nextStep;
  bool _saving = false;
  String? _message;

  void _save(CreatureDesignDraft value, int page) {
    setState(() {
      _draft = value;
      _step = page;
      _message = null;
    });
    widget.onDraftChanged(value);
  }

  void _origin(CreatureFounder selected) {
    _save(
      selected == _draft.founder
          ? _draft
          : CreatureDesignDraft(commandId: _draft.commandId, founder: selected),
      1,
    );
  }

  void _habitat(EcologyNiche niche, EcologyChoice choice) {
    final same =
        niche.id == _draft.nicheId &&
        _draft.answers[DecisionFamily.digit] == choice.id;
    _save(
      same
          ? _draft
          : CreatureDesignDraft(
              commandId: _draft.commandId,
              founder: niche.founder,
              nicheId: niche.id,
              answers: {DecisionFamily.digit: choice.id},
            ),
      2,
    );
  }

  void _answer(DecisionFamily family, String answer) {
    final same = _draft.answers[family] == answer;
    final kept = _draft.order.take(_step - 2).toSet()
      ..add(DecisionFamily.digit);
    _save(
      same
          ? _draft
          : CreatureDesignDraft(
              commandId: _draft.commandId,
              founder: _draft.founder,
              nicheId: _draft.nicheId,
              answers: {
                for (final entry in _draft.answers.entries)
                  if (kept.contains(entry.key) ||
                      _draft.migrated && !_draft.answers.containsKey(family))
                    entry.key: entry.value,
                family: answer,
              },
              migrated: _draft.migrated,
            ),
      (_step + 1).clamp(0, 4),
    );
  }

  void _back() {
    if (_saving) return;
    setState(() {
      if (_step == 4 && _draft.complete) {
        _editingFinal = !_editingFinal;
        if (_editingFinal) return;
      }
      if (_step > 0) _step--;
    });
  }

  bool _editingFinal = false;
  bool get _confirming => _step == 4 && _draft.complete && !_editingFinal;

  Map<DecisionFamily, EcologyChoice> get _choices => {
    for (final entry in _draft.answers.entries)
      if (EcologyChoice.byId(entry.value) case final EcologyChoice choice)
        entry.key: choice,
  };

  Set<DecisionFamily> _learned(Map<DecisionFamily, EcologyChoice> choices) {
    final available = [DecisionFamily.digit, ..._draft.order].where(
      (family) =>
          (choices[family]?.milestone.index ?? 999) <= widget.milestone.index,
    );
    final limit = ecologyDecisionCap(widget.milestone);
    final saved = _draft.learnNow;
    if (saved == null) return available.take(limit).toSet();
    return available
        .where(
          (family) => family == DecisionFamily.digit || saved.contains(family),
        )
        .take(limit)
        .toSet();
  }

  void _toggleLearned(
    Set<DecisionFamily> learned,
    DecisionFamily family,
    bool enabled,
  ) {
    if (!enabled) {
      learned.remove(family);
    } else if (learned.length < ecologyDecisionCap(widget.milestone)) {
      learned.add(family);
    } else {
      setState(
        () =>
            _message = 'Leave another skill for later before adding this one.',
      );
      return;
    }
    _save(
      CreatureDesignDraft(
        commandId: _draft.commandId,
        founder: _draft.founder,
        nicheId: _draft.nicheId,
        answers: _draft.answers,
        learnNow: learned,
        migrated: _draft.migrated,
      ),
      4,
    );
  }

  Future<void> _hatch(
    Map<DecisionFamily, EcologyChoice> choices,
    Set<DecisionFamily> learned,
    HatchPrice price,
  ) async {
    setState(() {
      _saving = true;
      _message = null;
    });
    final recipe = CreatureRecipe(
      ecologyPath: EcologyPath(
        founder: _draft.founder!,
        nicheId: _draft.nicheId!,
        decisions: {
          for (final entry in choices.entries)
            if (learned.contains(entry.key)) entry.key: entry.value,
        },
        intentions: {
          for (final entry in choices.entries)
            if (!learned.contains(entry.key)) entry.key: entry.value,
        },
      ),
    );
    final creature = await widget.onHatch(_draft.commandId, recipe, price);
    if (!mounted) return;
    if (creature != null) {
      setState(() => _saving = false);
      // Updating PopScope takes a frame before programmatic pop.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) Navigator.of(context).pop(creature);
      });
      return;
    }
    setState(() {
      _saving = false;
      _message =
          'The hatch was not saved. Check housing, your balance, and the new quote before trying again.';
    });
  }

  Widget _option(
    String title,
    String subtitle,
    VoidCallback onTap, {
    bool selected = false,
  }) => Card(
    child: ListTile(
      title: Text(title),
      subtitle: Text(subtitle),
      selected: selected,
      onTap: onTap,
      trailing: Icon(selected ? Icons.check : Icons.chevron_right),
    ),
  );

  String _question(DecisionFamily family, EcologyNiche niche) {
    final prior = _step == 2
        ? _choices[DecisionFamily.digit]
        : _choices[_draft.order[_step - 3]];
    final previous = switch (prior) {
      EcologyChoice.gatherPair => 'Two recovered digits wait on the step',
      EcologyChoice.keepFavorite => 'A favorite digit waits on the step',
      EcologyChoice.braceSlope =>
        'A loose digit has been caught against the slope',
      EcologyChoice.chase => 'One recovered digit has been put down',
      EcologyChoice.fitSupports => 'A fresh upright holds the new roof',
      EcologyChoice.readNotice => 'A folded work notice marks the next stop',
      EcologyChoice.collectBundles => 'A bundle of cut timber awaits a handoff',
      EcologyChoice.hurryLoads => 'The first load has reached the new roof',
      EcologyChoice.scoutEntrance => 'A scout has marked the doorway',
      EcologyChoice.hurryFlame => 'A warm lamp lights the path',
      EcologyChoice.linkedSignal => 'A signal flickers from the next post',
      EcologyChoice.carryTwoLights => 'Twin lamps meet at a bend',
      EcologyChoice.holdOffer => 'A neighbor is still holding a digit',
      EcologyChoice.relayLoad => 'A neighbor waits to pass a beam',
      EcologyChoice.inspectConflict => 'A worker pauses by a marked tile',
      EcologyChoice.coverUrgent => 'The urgent handoff is complete',
      null => 'The shift has begun',
    };
    final place = switch (niche.founder) {
      CreatureFounder.plant => 'by the roots',
      CreatureFounder.mammalian => 'near the den',
      CreatureFounder.arthropod => 'beside the husks',
      CreatureFounder.reptilian => 'along the warm path',
      CreatureFounder.fungal => 'under the lamp',
      CreatureFounder.gelColony => 'beside the pool',
    };
    return switch (family) {
      DecisionFamily.roof =>
        '$previous $place. A beam lies below the new roof. What does the helper do?',
      DecisionFamily.light =>
        '$previous $place. The entrance goes dark. What does the helper do?',
      DecisionFamily.coordination =>
        '$previous $place. Two workers reach a crossing with the same load. How does the helper respond?',
      DecisionFamily.digit => family.question,
    };
  }

  @override
  Widget build(BuildContext context) {
    final choices = _choices;
    final learned = _learned(choices);
    final price = widget.quote(learned.length);
    final blocked = widget.wallet(price);
    final theme = Theme.of(context).textTheme;
    final niche = ecologyNicheById(_draft.nicheId ?? '');
    final family = _step >= 2 && niche != null ? _draft.order[_step - 2] : null;

    return PopScope(
      canPop: !_saving && _step == 0,
      onPopInvokedWithResult: (popped, _) {
        if (!popped) _back();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: BackButton(onPressed: _saving ? () {} : null),
          title: const Text('Design a creature'),
        ),
        body: ListView(
          key: ValueKey((_step, _confirming)),
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 24),
          children: [
            Text(
              'Step ${_step + 1} of 5 · ${widget.balance()}',
              style: theme.labelLarge,
            ),
            const SizedBox(height: 8),
            if (_confirming) ...[
              Text('Hatch this creature?', style: theme.headlineSmall),
              const SizedBox(height: 8),
              for (final choice in choices.values)
                if (choice.family == DecisionFamily.digit)
                  Text('Learn now · ${choice.label}')
                else
                  CheckboxListTile(
                    title: Text(choice.label),
                    subtitle: Text(
                      learned.contains(choice.family)
                          ? choice.effect
                          : 'Training intention · ${choice.effect}',
                    ),
                    value: learned.contains(choice.family),
                    onChanged:
                        _saving ||
                            choice.milestone.index > widget.milestone.index
                        ? null
                        : (on) => _toggleLearned(
                            learned,
                            choice.family,
                            on == true,
                          ),
                  ),
              for (final item in blocked) Text(item),
              if (_message case final String message)
                Semantics(liveRegion: true, child: Text(message)),
              const SizedBox(height: 12),
              FilledButton(
                onPressed: _saving || blocked.isNotEmpty
                    ? null
                    : () => _hatch(choices, learned, price),
                child: Text(
                  _saving
                      ? 'Saving hatch…'
                      : 'Hatch · ${price.dna} DNA · ${price.rna} RNA',
                ),
              ),
              TextButton(
                onPressed: _saving ? null : _back,
                child: const Text('Back'),
              ),
            ] else if (_step == 0) ...[
              Text('Choose a lineage', style: theme.headlineSmall),
              for (final founder in CreatureFounder.values)
                _option(
                  founder.label,
                  _origins[founder]!,
                  () => _origin(founder),
                  selected: _draft.founder == founder,
                ),
            ] else if (_step == 1) ...[
              Text('A digit gets loose', style: theme.headlineSmall),
              for (final habitat in ecologyNiches.where(
                (item) => item.founder == _draft.founder,
              )) ...[
                Padding(
                  padding: const EdgeInsets.fromLTRB(0, 12, 0, 4),
                  child: Text(habitat.label, style: theme.titleMedium),
                ),
                Text(habitat.effect),
                for (final choice in EcologyChoice.values.where(
                  (item) =>
                      item.family == DecisionFamily.digit &&
                      item.milestone.index <= widget.milestone.index,
                ))
                  _option(
                    choice.label,
                    choice.effect,
                    () => _habitat(habitat, choice),
                    selected:
                        niche?.id == habitat.id &&
                        choices[DecisionFamily.digit] == choice,
                  ),
              ],
            ] else if (family != null && niche != null) ...[
              Text(family.question, style: theme.headlineSmall),
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 8),
                child: Text(_question(family, niche)),
              ),
              for (final choice in EcologyChoice.values.where(
                (item) => item.family == family,
              ))
                _option(
                  choice.label,
                  choice.milestone.index <= widget.milestone.index
                      ? choice.effect
                      : '${choice.effect} · Training at ${_milestone(choice.milestone)}',
                  () {
                    _editingFinal = false;
                    _answer(family, choice.id);
                  },
                  selected: choices[family] == choice,
                ),
              TextButton(
                onPressed: () {
                  _editingFinal = false;
                  _answer(family, _later);
                },
                child: const Text('Leave this lesson open'),
              ),
            ],
            if (_draft.migrated && !_confirming)
              const Text(
                'Your earlier choices are saved. Continue with the next question.',
              ),
          ],
        ),
      ),
    );
  }
}

String _milestone(GrowthMilestone value) => switch (value) {
  GrowthMilestone.opening => '4×4',
  GrowthMilestone.five => '5×5',
  GrowthMilestone.six => '6×6',
  GrowthMilestone.seven => '7×7',
  GrowthMilestone.eight => '8×8',
  GrowthMilestone.halo => 'Halo Fog',
  GrowthMilestone.arrows => 'Arrows',
};
