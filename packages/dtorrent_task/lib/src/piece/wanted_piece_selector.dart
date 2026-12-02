// NeonDL addition: only download pieces that overlap the selected files.
import 'package:dtorrent_task/src/peer/protocol/peer.dart';

import 'base_piece_selector.dart';
import 'piece.dart';
import 'piece_provider.dart';
import 'piece_selector.dart';

abstract class PieceFilter {
  bool wants(int index);
}

class _FilteredProvider implements PieceProvider {
  final PieceProvider inner;
  final Set<int> wanted;
  _FilteredProvider(this.inner, this.wanted);
  @override
  Piece? operator [](int index) => wanted.contains(index) ? inner[index] : null;
  @override
  int get length => inner.length;
  @override
  Set<int> get downloadingPieces => inner.downloadingPieces.where(wanted.contains).toSet();
  @override
  Map<int, Piece> get pieces => {
        for (final e in inner.pieces.entries)
          if (wanted.contains(e.key)) e.key: e.value
      };
}

class WantedPieceSelector implements PieceSelector, PieceFilter {
  final Set<int> wanted;
  final PieceSelector _base = BasePieceSelector();
  WantedPieceSelector(this.wanted);

  @override
  bool wants(int index) => wanted.contains(index);

  @override
  Piece? selectPiece(Peer peer, PieceProvider provider, [bool first = false, Set<int>? suggestPieces]) =>
      _base.selectPiece(peer, _FilteredProvider(provider, wanted), first, suggestPieces?.where(wanted.contains).toSet());

  @override
  void setPriorityPieces(Iterable<int> pieces) => _base.setPriorityPieces(pieces.where(wanted.contains));
}
