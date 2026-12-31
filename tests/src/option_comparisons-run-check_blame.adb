separate (Option_Comparisons.Run)
procedure Check_Blame is
begin
   Prepare ([+"init", +"-q"]);
   Prepare ([+"config", +"user.email", +"a@b"]);
   Prepare ([+"config", +"user.name", +"A"]);
   Date := +"2001-01-01T00:00:00+0000";
   Put ("lib.c", "int alpha(int x)" & LF & "{" & LF & ASCII.HT & "return x + 1;" & LF & "}" & LF & LF &
      "int beta(int y)" & LF & "{" & LF & ASCII.HT & "int z = y * 2;" & LF & ASCII.HT & "return z - 1;" &
      LF & "}" & LF & LF &
      "static void helper(void)" & LF & "{" & LF & ASCII.HT & "puts(""hello"");" & LF & ASCII.HT &
      "puts(""world"");" & LF &
      "}" & LF);
   Put ("nums", "ONE" & LF & "TWO" & LF & "THREE" & LF & "FOUR" & LF & "FIVE" & LF & "SIX" & LF & "SEVEN" & LF &
      "EIGHT" & LF);
   Put ("nonl", "no newline at end");
   Put ("empty", "");
   Prepare ([+"add", +"."]);
   Prepare ([+"commit", +"-qm", +"initial"]);
   Date := +"2002-01-01T00:00:00+0000";
   Put ("lib.c", "static void helper(void)" & LF & "{" & LF & ASCII.HT & "puts(""hello"");" & LF & ASCII.HT &
      "puts(""world"");" & LF & "}" & LF & LF & "int alpha(int x)" & LF & "{" & LF & ASCII.HT & "return x + 1;" & LF &
      "}" & LF & LF & "int beta(int y)" & LF & "{" & LF & ASCII.HT & "int z = y * 3;" & LF & ASCII.HT &
      "return z - 1;" & LF & "}" & LF);
   Prepare ([+"commit", +"-qam", +"move helper up", +"--author=Bob <bob@x.org>"]);
   Date := +"2003-01-01T00:00:00+0000";
   Put ("util.c", "#include <stdio.h>" & LF & LF & "static void helper(void)" & LF & "{" & LF & ASCII.HT &
      "puts(""hello"");" & LF & ASCII.HT & "puts(""world"");" & LF & "}" & LF & LF & "void extra(void)" &
      LF & "{" & LF & ASCII.HT &
      "puts(""extra"");" & LF & "}" & LF);
   Put ("lib.c", "int alpha(int x)" & LF & "{" & LF & ASCII.HT & "return x + 1;" & LF & "}" & LF & LF &
      "int beta(int y)" & LF & "{" & LF & ASCII.HT & "int z = y * 3;" & LF & ASCII.HT & "return z - 1;" &
      LF & "}" & LF);
   Put ("nums", "FIVE" & LF & "SIX" & LF & "SEVEN" & LF & "EIGHT" & LF & "ONE" & LF & "TWO" & LF & "THREE" & LF &
      "FOUR" & LF);
   Prepare ([+"add", +"."]);
   Prepare ([+"commit", +"-qm", +"split helper out, rotate nums", +"--author=Carol <carol@x.org>"]);
   Date := +"2004-01-01T00:00:00+0000";
   Replace_Text ("lib.c", "" & ASCII.HT, "    ");
   Prepare ([+"commit", +"-qam", +"reindent lib.c"]);
   Date := +"2005-01-01T00:00:00+0000";
   Prepare ([+"checkout", +"-qb", +"feat", +"HEAD~2"]);
   Put ("nums", "ONE" & LF & "TWO" & LF & "THREE" & LF & "FOUR!" & LF & "FIVE" & LF & "SIX" & LF & "SEVEN" & LF &
      "EIGHT" & LF & "NINE" & LF);
   Prepare ([+"commit", +"-qam", +"feat: four bang and nine", +"--author=Dan <dan@x.org>"]);
   Date := +"2006-01-01T00:00:00+0000";
   Prepare ([+"checkout", +"-q", +"main"]);
   Prepare ([+"merge", +"feat", +"-m", +"merge feat"]);
   Put ("nums", "FIVE" & LF & "SIX" & LF & "SEVEN" & LF & "EIGHT" & LF & "ONE" & LF & "TWO" & LF & "THREE" & LF &
      "FOUR!" & LF & "NINE" & LF);
   Prepare ([+"add", +"nums"]);
   Prepare ([+"commit", +"-qm", +"merge feat"]);
   Date := +"2007-01-01T00:00:00+0000";
   Prepare ([+"mv", +"nums", +"g"]);
   Put ("g", "FIVE" & LF & "SIX" & LF & "SEVEN" & LF & "EIGHT" & LF & "  ONE" & LF & "TWO" & LF & "THREE" & LF &
      "FOUR!" & LF & "NINE" & LF);
   Prepare ([+"commit", +"-qam", +"rename nums to g, indent one"]);
   Put (".mailmap", "Bob Builder <bob@x.org>" & LF);
   Prepare ([+"add", +".mailmap"]);
   Prepare ([+"commit", +"-qm", +"mailmap"]);
   Check ("plain", [+"blame", +"g"]);
   Check ("HEAD~1", [+"blame", +"HEAD~1", +"g"]);
   Check ("HEAD~2 nums", [+"blame", +"HEAD~2", +"nums"]);
   Check ("g HEAD~1", [+"blame", +"g", +"HEAD~1"]);
   Check ("-- g HEAD~1", [+"blame", +"--", +"g", +"HEAD~1"]);
   Check ("missing at rev", [+"blame", +"HEAD~2", +"g"]);
   Check ("nofile", [+"blame", +"nofile"]);
   Check ("bad rev", [+"blame", +"g", +"HEAD", +"nofile"]);
   Check ("-s", [+"blame", +"-s", +"g"]);
   Check ("-l", [+"blame", +"-l", +"g"]);
   Check ("-e", [+"blame", +"-e", +"g"]);
   Check ("-t", [+"blame", +"-t", +"g"]);
   Check ("-f", [+"blame", +"-f", +"lib.c"]);
   Check ("-n", [+"blame", +"-n", +"g"]);
   Check ("-c", [+"blame", +"-c", +"g"]);
   Check ("-b", [+"blame", +"-b", +"g"]);
   Check ("--root", [+"blame", +"--root", +"g"]);
   Check ("-w", [+"blame", +"-w", +"g"]);
   Check ("-fnsl", [+"blame", +"-fnsl", +"g"]);
   Check ("--abbrev=10", [+"blame", +"--abbrev=10", +"g"]);
   Check ("--abbrev=3", [+"blame", +"--abbrev=3", +"g"]);
   Check ("--no-abbrev", [+"blame", +"--no-abbrev", +"g"]);
   Check ("-L 2,4", [+"blame", +"-L", +"2,4", +"g"]);
   Check ("-L2,+2", [+"blame", +"-L2,+2", +"g"]);
   Check ("-L 4,-2", [+"blame", +"-L", +"4,-2", +"g"]);
   Check ("-L ,3", [+"blame", +"-L", +",3", +"g"]);
   Check ("-L 6,", [+"blame", +"-L", +"6,", +"g"]);
   Check ("-L /TWO/,+2", [+"blame", +"-L", +"/TWO/,+2", +"g"]);
   Check ("-L /TWO/,/FOUR/", [+"blame", +"-L", +"/TWO/,/FOUR/", +"g"]);
   Check ("-L 2,3 -L 5,6", [+"blame", +"-L", +"2,3", +"-L", +"5,6", +"g"]);
   Check ("-L 2,4 -L 3,5", [+"blame", +"-L", +"2,4", +"-L", +"3,5", +"g"]);
   Check ("-L 99", [+"blame", +"-L", +"99", +"g"]);
   Check ("-L 0", [+"blame", +"-L", +"0", +"g"]);
   Check ("-L 2,+0", [+"blame", +"-L", +"2,+0", +"g"]);
   Check ("-L /nomatch/", [+"blame", +"-L", +"/nomatch/", +"g"]);
   Check ("-L :beta", [+"blame", +"-L", +":beta", +"lib.c"]);
   Check ("-L :alpha", [+"blame", +"-L", +":alpha", +"lib.c"]);
   Check ("-L 5,6 -L :alpha", [+"blame", +"-L", +"5,6", +"-L", +":alpha", +"lib.c"]);
   Check ("-L /beta/,/^}/", [+"blame", +"-L", +"/beta/,/^}/", +"lib.c"]);
   Check ("-L 8 -L ^/alpha/,+2", [+"blame", +"-L", +"8", +"-L", +"^/alpha/,+2", +"lib.c"]);
   Check ("-L :zzz", [+"blame", +"-L", +":zzz", +"lib.c"]);
   Check ("-L bad regex", [+"blame", +"-L", +"/[/", +"lib.c"]);
   Check ("--porcelain", [+"blame", +"--porcelain", +"HEAD", +"g"]);
   Check ("--line-porcelain", [+"blame", +"--line-porcelain", +"HEAD", +"g"]);
   Check ("--incremental", [+"blame", +"--incremental", +"HEAD", +"g"]);
   Check ("--first-parent", [+"blame", +"--first-parent", +"g"]);
   Check ("range", [+"blame", +"HEAD~3..HEAD", +"g"]);
   Check ("^rev", [+"blame", +"^HEAD~3", +"g"]);
   Check ("sym range", [+"blame", +"HEAD~4...feat", +"g"]);
   Check ("--since", [+"blame", +"--since=2003-06-01", +"g"]);
   Check ("--since -b", [+"blame", +"--since=2005-06-01", +"-b", +"g"]);
   Check ("--reverse", [+"blame", +"--reverse", +"HEAD~6..HEAD~2", +"nums"]);
   Check ("--reverse one", [+"blame", +"--reverse", +"HEAD~6", +"--", +"g"]);
   Check ("--reverse -M", [+"blame", +"--reverse", +"-M", +"HEAD~6..HEAD~2", +"nums"]);
   Check ("--reverse --first-parent", [+"blame", +"--reverse", +"--first-parent", +"HEAD~6..HEAD~2", +"nums"]);
   Check ("--reverse --first-parent norange", [+"blame", +"--reverse", +"--first-parent", +"HEAD~4", +"nums"]);
   Check ("--reverse off chain", [+"blame", +"--reverse", +"--first-parent", +"feat~1..HEAD", +"nums"]);
   Check ("--reverse porcelain", [+"blame", +"--reverse", +"--porcelain", +"HEAD~6..HEAD~2", +"nums"]);
   Check ("two tips", [+"blame", +"HEAD", +"feat", +"nums"]);
   Check ("lib -M", [+"blame", +"-M", +"HEAD~5", +"lib.c"]);
   Check ("lib -M1", [+"blame", +"-M1", +"HEAD~5", +"lib.c"]);
   Check ("util -C", [+"blame", +"-C", +"util.c"]);
   Check ("util -C -C", [+"blame", +"-C", +"-C", +"util.c"]);
   Check ("util -C -C -C", [+"blame", +"-C", +"-C", +"-C", +"util.c"]);
   Check ("util -C5", [+"blame", +"-C5", +"util.c"]);
   Check ("find-copies-harder", [+"blame", +"--find-copies-harder", +"util.c"]);
   Check ("nums -M", [+"blame", +"-M", +"HEAD~2", +"nums"]);
   Check ("nums -M -n -f", [+"blame", +"-M", +"-n", +"-f", +"HEAD~2", +"nums"]);
   Check ("nums -C first-parent", [+"blame", +"-C", +"--first-parent", +"HEAD~2", +"nums"]);
   Check ("ignore reindent", [+"blame", +"--ignore-rev", +"HEAD~4", +"lib.c"]);
   Check ("ignore porcelain", [+"blame", +"--ignore-rev", +"HEAD~4", +"--porcelain", +"lib.c"]);
   Check ("ignore -w", [+"blame", +"-w", +"--ignore-rev", +"HEAD~4", +"lib.c"]);
   Check ("ignore two", [+"blame", +"--ignore-rev", +"HEAD~4", +"--ignore-rev", +"HEAD~5", +"lib.c"]);
   Prepare ([+"config", +"blame.markIgnoredLines", +"true"]);
   Prepare ([+"config", +"blame.markUnblamableLines", +"true"]);
   Check ("ignore marks", [+"blame", +"--ignore-rev", +"HEAD~4", +"lib.c"]);
   Check ("ignore marks nums", [+"blame", +"--ignore-rev", +"HEAD~5", +"HEAD~2", +"nums"]);
   Check ("ignore marks porcelain", [+"blame", +"--ignore-rev", +"HEAD~4", +"--line-porcelain", +"lib.c"]);
   Prepare ([+"config", +"--unset", +"blame.markIgnoredLines"]);
   Prepare ([+"config", +"--unset", +"blame.markUnblamableLines"]);
   Check ("ignore bad", [+"blame", +"--ignore-rev", +"nope", +"g"]);
   Put (".ignore", Git_Text ([+"rev-parse", +"HEAD~4"]));
   Check ("ignore-revs-file", [+"blame", +"--ignore-revs-file", +".ignore", +"lib.c"]);
   Prepare ([+"config", +"blame.ignoreRevsFile", +".ignore"]);
   Check ("ignore-revs-file config", [+"blame", +"lib.c"]);
   Check ("ignore-revs-file reset", [+"blame", +"--ignore-revs-file", +"", +"lib.c"]);
   Prepare ([+"config", +"--unset", +"blame.ignoreRevsFile"]);
   Check ("ignore-revs-file missing", [+"blame", +"--ignore-revs-file", +"nofile", +"g"]);
   Check ("nonl", [+"blame", +"nonl"]);
   Check ("nonl -p", [+"blame", +"-p", +"nonl"]);
   Check ("empty", [+"blame", +"empty"]);
   Check ("empty -L", [+"blame", +"-L", +"1", +"empty"]);
   Check ("mailmap -e", [+"blame", +"-e", +"lib.c"]);
   Check ("mailmap -p", [+"blame", +"-p", +"HEAD", +"lib.c"]);
   Check ("--show-stats", [+"blame", +"--show-stats", +"-M", +"lib.c"]);
   Check ("--score-debug", [+"blame", +"--score-debug", +"-M", +"HEAD~2", +"nums"]);
   Check ("--color-lines", [+"blame", +"--color-lines", +"g"]);
   Check ("--color-by-age", [+"blame", +"--color-by-age", +"g"]);
   Prepare ([+"config", +"blame.coloring", +"highlightRecent"]);
   Prepare ([+"config", +"color.blame.highlightRecent", +"yellow,2004-01-01,green"]);
   Check ("coloring config", [+"blame", +"g"]);
   Prepare ([+"config", +"--unset", +"blame.coloring"]);
   Prepare ([+"config", +"--unset", +"color.blame.highlightRecent"]);
   Prepare ([+"config", +"color.blame.repeatedLines", +"magenta"]);
   Check ("repeated color", [+"blame", +"--color-lines", +"g"]);
   Prepare ([+"config", +"--unset", +"color.blame.repeatedLines"]);
   Prepare ([+"config", +"blame.showRoot", +"true"]);
   Prepare ([+"config", +"blame.blankBoundary", +"true"]);
   Prepare ([+"config", +"blame.showEmail", +"true"]);
   Prepare ([+"config", +"blame.date", +"short"]);
   Check ("config layout", [+"blame", +"g"]);
   Prepare ([+"config", +"--unset", +"blame.showRoot"]);
   Prepare ([+"config", +"--unset", +"blame.blankBoundary"]);
   Prepare ([+"config", +"--unset", +"blame.showEmail"]);
   Prepare ([+"config", +"--unset", +"blame.date"]);
   Check ("--date=short", [+"blame", +"--date=short", +"g"]);
   Check ("--date=relative -L1,2", [+"blame", +"--date=relative", +"-L", +"1,2", +"g"]);
   Check ("--date=raw", [+"blame", +"--date=raw", +"g"]);
   Check ("--date=unix", [+"blame", +"--date=unix", +"g"]);
   Check ("--date=rfc", [+"blame", +"--date=rfc", +"g"]);
   Check ("--date=iso-strict", [+"blame", +"--date=iso-strict", +"g"]);
   Check ("--date=human", [+"blame", +"--date=human", +"g"]);
   Check ("--date=default", [+"blame", +"--date=default", +"g"]);
   Check ("--date=format:%Y", [+"blame", +"--date=format:%Y", +"g"]);
   Check ("--date=bad", [+"blame", +"--date=bad", +"g"]);
   Check ("--contents -s", [+"blame", +"-s", +"--contents", +"util.c", +"g"]);
   Check ("--contents missing", [+"blame", +"--contents", +"nofile", +"g"]);
   Check ("--contents --reverse", [+"blame", +"--contents", +"util.c", +"--reverse", +"HEAD~2..HEAD", +"g"]);
   Check ("--minimal", [+"blame", +"--minimal", +"lib.c"]);
   Check ("--diff-algorithm=patience", [+"blame", +"--diff-algorithm=patience", +"lib.c"]);
   Check ("--diff-algorithm=bad", [+"blame", +"--diff-algorithm=bad", +"lib.c"]);
   Check ("--no-indent-heuristic", [+"blame", +"--no-indent-heuristic", +"lib.c"]);
   Check ("--progress porcelain", [+"blame", +"--progress", +"--porcelain", +"g"]);
   Check ("--no-follow", [+"blame", +"--no-follow", +"g"]);
   Check ("annotate", [+"annotate", +"g"]);
end Check_Blame;
