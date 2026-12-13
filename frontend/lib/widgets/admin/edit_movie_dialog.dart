import 'package:flutter/material.dart';
import '../../models/movie.dart';

/// Valeurs saisies dans le formulaire d'édition d'un film.
class MovieEdits {
  final String title;
  final int year;
  final String overview;
  final double voteAverage;
  final double pacing;
  final List<String> genres;
  final List<String> atmosphereTags;

  const MovieEdits({
    required this.title,
    required this.year,
    required this.overview,
    required this.voteAverage,
    required this.pacing,
    required this.genres,
    required this.atmosphereTags,
  });
}

/// Formulaire d'édition ; renvoie [MovieEdits] à l'enregistrement, sinon null.
class EditMovieDialog extends StatefulWidget {
  final MovieDetail movie;
  final List<String> allTags;

  const EditMovieDialog({
    super.key,
    required this.movie,
    required this.allTags,
  });

  @override
  State<EditMovieDialog> createState() => _EditMovieDialogState();
}

class _EditMovieDialogState extends State<EditMovieDialog> {
  late final MovieDetail _movie = widget.movie;
  late final _title = TextEditingController(text: _movie.title);
  late final _year = TextEditingController(text: '${_movie.year}');
  late final _rating = TextEditingController(
    text: _movie.voteAverage.toStringAsFixed(1),
  );
  late final _overview = TextEditingController(text: _movie.overview ?? '');
  late final _genres = TextEditingController(text: _movie.genres.join(', '));
  late double _pacing = _movie.pacing.clamp(0.0, 1.0);
  late final Set<String> _tags = _movie.atmosphereTags.toSet();

  @override
  void dispose() {
    for (final controller in [_title, _year, _rating, _overview, _genres]) {
      controller.dispose();
    }
    super.dispose();
  }

  MovieEdits _edits() {
    return MovieEdits(
      title: _title.text.trim(),
      year: int.tryParse(_year.text.trim()) ?? _movie.year,
      overview: _overview.text.trim(),
      voteAverage: double.tryParse(_rating.text.trim()) ?? _movie.voteAverage,
      pacing: _pacing,
      genres: _genres.text
          .split(',')
          .map((genre) => genre.trim())
          .where((genre) => genre.isNotEmpty)
          .toList(),
      atmosphereTags: _tags.toList(),
    );
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text('Modifier : ${_movie.title}'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              ..._metadataFields(),
              const SizedBox(height: 12),
              Text('Rythme (pacing) : ${_pacing.toStringAsFixed(2)}'),
              Slider(
                value: _pacing,
                min: 0.0,
                max: 1.0,
                onChanged: (value) => setState(() => _pacing = value),
              ),
              if (widget.allTags.isNotEmpty) ..._tagPicker(),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: const Text('Annuler'),
        ),
        ElevatedButton(
          onPressed: () => Navigator.of(context).pop(_edits()),
          child: const Text('Enregistrer'),
        ),
      ],
    );
  }

  List<Widget> _metadataFields() {
    return [
      TextField(
        controller: _title,
        decoration: const InputDecoration(labelText: 'Titre'),
      ),
      const SizedBox(height: 10),
      Row(
        children: [
          Expanded(child: _numberField(_year, 'Année')),
          const SizedBox(width: 12),
          Expanded(child: _numberField(_rating, 'Note TMDb')),
        ],
      ),
      const SizedBox(height: 10),
      TextField(
        controller: _genres,
        decoration: const InputDecoration(
          labelText: 'Genres (séparés par des virgules)',
        ),
      ),
      const SizedBox(height: 10),
      TextField(
        controller: _overview,
        maxLines: 3,
        decoration: const InputDecoration(labelText: 'Synopsis'),
      ),
    ];
  }

  Widget _numberField(TextEditingController controller, String label) {
    return TextField(
      controller: controller,
      keyboardType: TextInputType.number,
      decoration: InputDecoration(labelText: label),
    );
  }

  List<Widget> _tagPicker() {
    return [
      const SizedBox(height: 8),
      const Text('Tags d’atmosphère :'),
      const SizedBox(height: 6),
      Wrap(
        spacing: 6,
        runSpacing: 6,
        children: widget.allTags.map((tag) {
          return FilterChip(
            label: Text(tag),
            selected: _tags.contains(tag),
            onSelected: (value) =>
                setState(() => value ? _tags.add(tag) : _tags.remove(tag)),
          );
        }).toList(),
      ),
    ];
  }
}
