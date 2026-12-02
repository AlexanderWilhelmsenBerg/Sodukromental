part of 'campaign.dart';

extension CampaignSocial on Campaign {
  List<CreatureBond> get bonds => List.unmodifiable(_bonds.values);
  List<SocialMoment> get socialMoments => List.unmodifiable(_socialMoments);
  int get socialActiveMs => _socialActiveMs;
  Set<String> get reservedSocialGlyphIds => {
    for (final moment in _socialMoments)
      if (moment.glyphId case final String id) id,
  };

  String _bondKey(String a, String b) =>
      a.compareTo(b) <= 0 ? '$a\u0000$b' : '$b\u0000$a';

  CreatureBond? bondBetween(String firstId, String secondId) =>
      _bonds[_bondKey(firstId, secondId)];

  CreatureBond _relationship(Creature first, Creature second) =>
      _bonds.putIfAbsent(
        _bondKey(first.id, second.id),
        () => CreatureBond.initial(first, second),
      );

  bool workApart(String firstId, String secondId) =>
      _setPairSeparated(firstId, secondId, true);

  bool allowMeetings(String firstId, String secondId) =>
      _setPairSeparated(firstId, secondId, false);

  bool _setPairSeparated(String firstId, String secondId, bool separated) {
    final bond = bondBetween(firstId, secondId);
    if (bond == null || bond.separated == separated) return false;
    bond.separated = separated;
    _socialMoments.removeWhere((moment) {
      if (!moment.involves(firstId) || !moment.involves(secondId)) {
        return false;
      }
      _settleSocialDecision(moment, outcome: 0);
      return true;
    });
    _changed();
    return true;
  }

  bool returnSocialGlyph(String glyphId) {
    final before = _socialMoments.length;
    _socialMoments.removeWhere((moment) {
      if (moment.glyphId != glyphId) return false;
      _settleSocialDecision(moment, outcome: 0);
      return true;
    });
    if (_socialMoments.length == before) return false;
    _changed();
    return true;
  }

  void recordSocialCooperation(String firstId, String secondId) {
    final first = _worker(firstId);
    final second = _worker(secondId);
    if (first == null || second == null || first == second) return;
    _relationship(first, second).recordCooperation();
    _changed();
  }

  bool _advanceSocial(int activeDelta, {required bool visible}) {
    if (!visible || activeDelta <= 0) return false;
    _socialActiveMs += activeDelta;
    final busy = {
      ...jobs.map((job) => job.workerId),
      ...offers.map((offer) => offer.workerId),
      ..._needs.trips.keys,
      if (board.fog != FogKind.none &&
          _current.queue.any((request) => request.kind == TaskKind.torch))
        ...fogStaffing.assignedWorkerIds,
      if (weather.carrierId case final String workerId) workerId,
    };
    final before = _socialMoments.length;
    _socialMoments.removeWhere((moment) {
      final interrupted =
          antics == Antics.off ||
          (moment.kind != SocialMomentKind.handoff &&
              (busy.contains(moment.firstId) ||
                  busy.contains(moment.secondId)));
      if (interrupted) {
        _settleSocialDecision(moment, outcome: 0);
        return true;
      }
      if (moment.dueActiveMs > _socialActiveMs) return false;
      final bond = bondBetween(moment.firstId, moment.secondId);
      final outcome = switch (moment.kind) {
        SocialMomentKind.argument || SocialMomentKind.tussle => -1,
        SocialMomentKind.avoidance || SocialMomentKind.standOff => 0,
        _ => 1,
      };
      if (outcome == 1) bond?.recordCooperation();
      if (outcome == -1) bond?.recordDispute(_socialActiveMs);
      _settleSocialDecision(moment, outcome: outcome);
      return true;
    });
    var changed = before != _socialMoments.length;
    if (antics == Antics.off ||
        libraryChallenge ||
        _socialActiveMs - _lastSocialOpportunityAt < 8000) {
      return changed;
    }
    _lastSocialOpportunityAt = _socialActiveMs;

    // A working pair can acknowledge a real same-project handoff before
    // unrelated free residents start their own encounter.
    changed |= _socialHandoffs();
    final reserved = {
      for (final moment in _socialMoments) ...[moment.firstId, moment.secondId],
    };
    final free = _creatures
        .where(
          (resident) =>
              !reserved.contains(resident.id) &&
              !busy.contains(resident.id) &&
              (_nextSocialAt[resident.id] ?? 0) <= _socialActiveMs &&
              _needs.residents[resident.id]?._next == null,
        )
        .toList();
    if (free.length < 2) return changed;
    final start = (_socialActiveMs ~/ 8000) % free.length;
    for (var step = 0; step < free.length; step++) {
      if (_socialMoments
              .where((moment) => moment.kind != SocialMomentKind.handoff)
              .length >=
          2) {
        break;
      }
      final initiator = free[(start + step) % free.length];
      if (reserved.contains(initiator.id)) continue;
      final candidates =
          free.where((resident) {
            if (initiator.id == resident.id || reserved.contains(resident.id)) {
              return false;
            }
            final bond = _relationship(initiator, resident);
            return !bond.separated &&
                (bond.lastDisputeActiveMs == null ||
                    _socialActiveMs - bond.lastDisputeActiveMs! >= 60000);
          }).toList()..sort((a, b) {
            final right = _relationship(initiator, b).affinity;
            final left = _relationship(initiator, a).affinity;
            return left == right ? a.id.compareTo(b.id) : right.compareTo(left);
          });
      if (candidates.isEmpty) continue;
      final partner = candidates.first;
      final moment = _beginMeeting(initiator, partner);
      _socialMoments.add(moment);
      for (final id in [initiator.id, partner.id]) {
        _nextSocialAt[id] = _socialActiveMs + 8000;
        reserved.add(id);
      }
      changed = true;
    }
    return changed;
  }

  bool _socialHandoffs() {
    final activeJobs = jobs;
    for (var i = 0; i < activeJobs.length; i++) {
      for (var j = i + 1; j < activeJobs.length; j++) {
        final firstJob = activeJobs[i];
        final secondJob = activeJobs[j];
        if (firstJob.projectId == null ||
            firstJob.projectId != secondJob.projectId ||
            firstJob.workerId == secondJob.workerId ||
            _socialHandoffJobs.contains(secondJob.id) ||
            _socialMoments.any(
              (moment) =>
                  moment.involves(firstJob.workerId) ||
                  moment.involves(secondJob.workerId),
            )) {
          continue;
        }
        final first = _worker(firstJob.workerId);
        final second = _worker(secondJob.workerId);
        if (first == null || second == null) continue;
        final bond = _relationship(first, second);
        if (!bond.friends || bond.separated) continue;
        _socialHandoffJobs.add(secondJob.id);
        final remaining = math.max(0, secondJob.dueAt - _clock);
        final relayBonus =
            first.workProfile.has(EcologyChoice.relayLoad.id) ||
            second.workProfile.has(EcologyChoice.relayLoad.id);
        secondJob.dueAt =
            _clock + (remaining * (relayBonus ? .85 : 1.0)).ceil();
        _socialMoments.add(
          _moment(
            first,
            second,
            SocialMomentKind.handoff,
            duration: 1600,
            jobId: secondJob.id,
          ),
        );
        if ([
          ...firstJob.glyphs,
          ...secondJob.glyphs,
        ].any((glyph) => glyph.role == MaterialRole.beam)) {
          _witnessEcology(
            'neighbor-finished-beam',
            participantIds: [first.id, second.id],
          );
        }
        return true;
      }
    }
    return false;
  }

  SocialMoment _beginMeeting(Creature first, Creature second) {
    final bond = _relationship(first, second);
    final sequence =
        (_socialActiveMs ~/ 8000) +
        first.id.codeUnits.fold<int>(0, (total, unit) => total + unit);
    if (bond.rivals) {
      final kind = bond.band == RelationshipBand.hatred && antics == Antics.full
          ? SocialMomentKind.tussle
          : SocialMomentKind.argument;
      return _moment(first, second, kind, duration: 2200);
    }

    if (antics == Antics.full &&
        first.disposition.tidiness < 25 &&
        (sequence % 4 == 0)) {
      final glyph = starterGlyphs
          .where(
            (item) =>
                !_claimedGlyphs.contains(item.id) &&
                !_materialQueue.any((request) => request.glyphId == item.id),
          )
          .firstOrNull;
      if (glyph != null) {
        return _moment(
          first,
          second,
          SocialMomentKind.returnGlyph,
          duration: 4000,
          glyphId: glyph.id,
        );
      }
    }

    final options = [
      SocialMomentKind.walkTogether,
      if (antics == Antics.full && first.disposition.boldness >= 32)
        SocialMomentKind.ballToss,
      if (antics == Antics.full && first.disposition.curiosity >= 40)
        SocialMomentKind.chase,
      if (bond.friends) SocialMomentKind.hug,
    ];
    final decisionId =
        '$runId:social:${first.id}:${second.id}:$_socialActiveMs';
    final learnedKind = options.length > 1
        ? chooseResidentActivity(first.id, [
            for (final kind in options)
              ResidentActivityOption(
                id: kind.name,
                family: ResidentActivity.socialize,
                verb: kind.name,
                category: 'neighbor',
                targetId: second.id,
                affinity: bond.affinity,
                estimateMs: 2400,
              ),
          ], decisionId: decisionId)
        : null;
    final kind =
        options.where((type) => type.name == learnedKind).firstOrNull ??
        options[sequence % options.length];
    final replyId = '$decisionId:reply';
    final reply = chooseResidentActivity(second.id, [
      ResidentActivityOption(
        id: 'accept',
        family: ResidentActivity.socialize,
        verb: 'accept',
        category: 'neighbor',
        targetId: first.id,
        affinity: bond.affinity,
        estimateMs: 0,
      ),
      const ResidentActivityOption(
        id: 'decline',
        family: ResidentActivity.socialize,
        verb: 'decline',
        category: 'neighbor',
        estimateMs: 0,
      ),
    ], decisionId: replyId);
    final declined =
        reply == 'decline' ||
        (reply == null &&
            !bond.friends &&
            second.disposition.sociability < 30 &&
            sequence.isOdd);
    if (declined) {
      settleResidentActivity(first.id, decisionId, outcome: -1);
      settleResidentActivity(second.id, replyId);
      return _moment(first, second, SocialMomentKind.avoidance, duration: 1600);
    }
    final duration = switch (kind) {
      SocialMomentKind.ballToss || SocialMomentKind.chase => 4200,
      SocialMomentKind.walkTogether => 3500,
      _ => 2400,
    };
    return _moment(
      first,
      second,
      kind,
      duration: duration,
      decisionId: decisionId,
      replyId: replyId,
      ballMissed: kind == SocialMomentKind.ballToss && sequence % 4 == 1,
    );
  }

  void _settleSocialDecision(SocialMoment moment, {required int outcome}) {
    if (moment.decisionId case final String decision) {
      settleResidentActivity(moment.firstId, decision, outcome: outcome);
    }
    if (moment.replyId case final String reply) {
      settleResidentActivity(moment.secondId, reply, outcome: outcome);
    }
  }

  SocialMoment _moment(
    Creature first,
    Creature second,
    SocialMomentKind kind, {
    required int duration,
    String? jobId,
    String? glyphId,
    bool ballMissed = false,
    String? decisionId,
    String? replyId,
  }) => SocialMoment(
    id: 'social:${first.id}:${second.id}:$_socialActiveMs',
    firstId: first.id,
    secondId: second.id,
    kind: kind,
    startedActiveMs: _socialActiveMs,
    dueActiveMs: _socialActiveMs + duration,
    jobId: jobId,
    glyphId: glyphId,
    ballMissed: ballMissed,
    decisionId: decisionId,
    replyId: replyId,
  );
}
