"""Bounded first spoken clauses using Pipecat's sentence aggregation semantics."""
import re
from pipecat.utils.text.simple_text_aggregator import SimpleTextAggregator
from pipecat.utils.text.base_text_aggregator import Aggregation, AggregationType


class SpeechSegmentAggregator(SimpleTextAggregator):
    def __init__(self, *, first_words=12, later_words=32):
        super().__init__()
        self.first_words = first_words
        self.later_words = later_words
        # A comma is where people breathe. Cutting there starts the voice sooner
        # and never leaves a last word alone after an odd pause.
        # Every cut also starts the tune of the voice again, so pieces grow as
        # soon as enough is playing to make a longer one in the meantime.
        self.clauses = 4, 6, 14
        self.pieces = 0
        self._sentence_tokenizer_available = True

    async def aggregate(self, text):
        for char in text:
            if self._sentence_tokenizer_available:
                try:
                    async for sentence in super().aggregate(char):
                        self.pieces += 1
                        yield sentence
                except (LookupError, OSError):
                    # The parent already buffered this character. Windows data
                    # redirection, missing Punkt data or a denied cache read must
                    # never discard a streamed word or abort a spoken clause.
                    # Keep that buffer, then use our bounded word cuts for this
                    # service's lifetime; do not disable NLTK's path protection.
                    self._sentence_tokenizer_available = False
            else:
                self._text += char
            # Wait for a word boundary; never split a streamed number or URL.
            pending = self._text
            limit = self.later_words if self.pieces else self.first_words
            if not pending or not char.isspace():
                continue
            words = pending.split()
            clause = self.clauses[min(self.pieces, len(self.clauses) - 1)]
            breath = words and words[-1][-1] in ',;:' and len(words) >= clause
            if not breath and len(words) < limit:
                continue
            if not breath and any(re.search(r'(?:\d|https?://|www\.|[£$€])', word) for word in words[-2:]):
                continue
            self._text = ''
            self._needs_lookahead = False
            self.pieces += 1
            yield Aggregation(text=pending.strip(), type=AggregationType.SENTENCE)

    async def reset(self):
        await super().reset()
        self.pieces = 0

    async def handle_interruption(self):
        await super().handle_interruption()
        self.pieces = 0
