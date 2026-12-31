separate (Option_Comparisons.Run)
procedure Check_Shortlog is
begin
   --  Bytes above 127 are spelled out: a literal is compiled to Latin-1,
   --  which is no UTF-8, and Windows starts no program with it.
   Prepare ([+"init", +"-q"]);
   Prepare ([+"config", +"user.email", +"a@b"]);
   Prepare ([+"config", +"user.name", +"A"]);
   Author_Commit ("main", "A", "a@b", "first commit");
   Author_Commit ("main", "Bob Builder", "bob@x.org", "Bob adds a thing");
   Author_Commit ("main", "A", "a@b", "[PATCH 3/7] patch-style subject");
   Author_Commit ("main", "Carol", "carol@x.org", "multi line subject" & LF & "second line" & LF & LF & "body text");
   Author_Commit ("main", "A", "a@b", "   leading spaces subject   ");
   Author_Commit ("main", "Bob Builder", "bob@x.org", "Signed off work" & LF & LF &
      "Signed-off-by: Carol <carol@x.org>" & LF & "Reviewed-by: Dan <dan@x.org>" & LF &
      "Signed-off-by: Bob Builder <bob@x.org>");
   Author_Commit ("main", Character'Val (16#C3#) & Character'Val (16#89#) & "mile Zola", "emile@x.org",
      "Accented author with a very long subject line that will certainly need wrapping at seventy six columns or so");
   Prepare ([+"checkout", +"-qb", +"side"]);
   Author_Commit ("side", "Dan", "dan@x.org", "side one");
   Author_Commit ("side", "Dan", "dan@x.org", "side two");
   Prepare ([+"checkout", +"-q", +"main"]);
   Advance (86_400);
   Prepare ([+"-c", +"user.name=Merger", +"-c", +"user.email=m@x.org", +"merge", +"-q", +"--no-ff", +"side", +"-m",
      +"merge side"]);
   Author_Commit ("main", "A", "a@b", "empty-ish");
   Prepare ([+"commit", +"-q", +"--allow-empty", +"--allow-empty-message", +"-m", +""]);
   Author_Commit ("main", "A", "a@b", "committer differs", [+"GIT_COMMITTER_NAME=Other",
      +"GIT_COMMITTER_EMAIL=o@x.org"]);
   Put (".mailmap", "Robert Builder <bob@x.org>" & LF);
   Prepare ([+"add", +".mailmap"]);
   Author_Commit ("main", "A", "a@b", "mailmap");
   Check ("plain", [+"shortlog", +"HEAD"]);
   Check ("HEAD", [+"shortlog", +"HEAD"]);
   Check ("-s", [+"shortlog", +"-s", +"HEAD"]);
   Check ("-n", [+"shortlog", +"-n", +"HEAD"]);
   Check ("-sn", [+"shortlog", +"-sn", +"HEAD"]);
   Check ("-sne", [+"shortlog", +"-sne", +"HEAD"]);
   Check ("-e", [+"shortlog", +"-e", +"HEAD"]);
   Check ("-c", [+"shortlog", +"-c", +"HEAD"]);
   Check ("-cs", [+"shortlog", +"-cs", +"HEAD"]);
   Check ("--committer", [+"shortlog", +"--committer", +"-s", +"HEAD"]);
   Check ("--numbered --summary --email", [+"shortlog", +"--numbered", +"--summary", +"--email", +"HEAD"]);
   Check ("--group=author", [+"shortlog", +"--group=author", +"-s", +"HEAD"]);
   Check ("--group=committer", [+"shortlog", +"--group=committer", +"-s", +"HEAD"]);
   Check ("--group both", [+"shortlog", +"--group=author", +"--group=committer", +"-s", +"HEAD"]);
   Check ("--group both -e", [+"shortlog", +"--group=author", +"--group=committer", +"-se", +"HEAD"]);
   Check ("--group=trailer", [+"shortlog", +"--group=trailer:Signed-off-by", +"HEAD"]);
   Check ("--group=trailer -s", [+"shortlog", +"-s", +"--group=trailer:signed-off-by", +"HEAD"]);
   Check ("--group=trailer two", [+"shortlog", +"-s", +"--group=trailer:Signed-off-by", +"--group=trailer:Reviewed-by",
      +"HEAD"]);
   Check ("--group=trailer + author", [+"shortlog", +"-s", +"--group=trailer:Signed-off-by", +"--group=author",
      +"HEAD"]);
   Check ("--group=format", [+"shortlog", +"--group=format:%an", +"HEAD"]);
   Check ("--group=format -s", [+"shortlog", +"-s", +"--group=%cn <%ce>"]);
   Check ("--group=format two", [+"shortlog", +"-s", +"--group=format:%an", +"--group=format:%cn", +"HEAD"]);
   Check ("--group bad", [+"shortlog", +"--group=nope", +"HEAD"]);
   Check ("--no-group", [+"shortlog", +"--group=committer", +"--no-group", +"-s", +"HEAD"]);
   Check ("-w", [+"shortlog", +"-w", +"HEAD"]);
   Check ("-w40", [+"shortlog", +"-w40", +"HEAD"]);
   Check ("-w40,2,4", [+"shortlog", +"-w40,2,4", +"HEAD"]);
   Check ("-w,3", [+"shortlog", +"-w,3", +"HEAD"]);
   Check ("-w0", [+"shortlog", +"-w0", +"HEAD"]);
   Check ("-w20,25", [+"shortlog", +"-w20,25", +"HEAD"]);
   Check ("-wx", [+"shortlog", +"-wx", +"HEAD"]);
   Check ("-w -e", [+"shortlog", +"-we", +"HEAD"]);
   Check ("--format", [+"shortlog", +"--format=%h %s"]);
   Check ("--format=%s", [+"shortlog", +"--format=%s", +"HEAD"]);
   Check ("--pretty=format:", [+"shortlog", +"--pretty=format:%an: %s"]);
   Check ("--pretty=short", [+"shortlog", +"--pretty=short", +"HEAD"]);
   Check ("--pretty=oneline", [+"shortlog", +"--pretty=oneline", +"HEAD"]);
   Check ("--format=%ad --date=short", [+"shortlog", +"--format=%ad %s", +"--date=short"]);
   Check ("--format=%ad", [+"shortlog", +"--format=%ad", +"HEAD"]);
   Check ("--no-merges", [+"shortlog", +"--no-merges", +"HEAD"]);
   Check ("--merges", [+"shortlog", +"--merges", +"HEAD"]);
   Check ("--first-parent", [+"shortlog", +"--first-parent", +"HEAD"]);
   Check ("--all", [+"shortlog", +"--all", +"-s"]);
   Check ("--branches", [+"shortlog", +"--branches", +"-s"]);
   Check ("range", [+"shortlog", +"HEAD~5..HEAD"]);
   Check ("range2", [+"shortlog", +"-s", +"side..main"]);
   Check ("^rev", [+"shortlog", +"-s", +"^side", +"main"]);
   Check ("-3", [+"shortlog", +"-3", +"HEAD"]);
   Check ("--max-count=2", [+"shortlog", +"--max-count=2", +"HEAD"]);
   Check ("--skip=2 -3", [+"shortlog", +"--skip=2", +"-3", +"HEAD"]);
   Check ("--since", [+"shortlog", +"--since=2001-09-12", +"HEAD"]);
   Check ("--until", [+"shortlog", +"--until=2001-09-12", +"HEAD"]);
   Check ("--author", [+"shortlog", +"--author=Bob", +"HEAD"]);
   Check ("--author -i", [+"shortlog", +"--author=bob", +"-i", +"HEAD"]);
   Check ("--grep", [+"shortlog", +"--grep=side", +"HEAD"]);
   Check ("--grep two --all-match", [+"shortlog", +"--grep=side", +"--grep=one", +"--all-match", +"HEAD"]);
   Check ("--invert-grep", [+"shortlog", +"--grep=side", +"--invert-grep", +"-s", +"HEAD"]);
   Check ("--reverse", [+"shortlog", +"--reverse", +"HEAD"]);
   Check ("-- path", [+"shortlog", +"--", +"f_side"]);
   Check ("path", [+"shortlog", +"f_main", +"-s"]);
   Check ("bad rev", [+"shortlog", +"nope"]);
   Check ("--output", [+"shortlog", +"--output=out.txt", +"-s", +"HEAD"]);
   Check ("--group=trailer -e", [+"shortlog", +"-se", +"--group=trailer:Signed-off-by", +"HEAD"]);
   Check ("-c --group=trailer", [+"shortlog", +"-s", +"-c", +"--group=trailer:Reviewed-by", +"HEAD"]);
   Put ("log_short.txt", Git_Text ([+"log", +"--pretty=short"]));
   Put ("log_full.txt", Git_Text ([1 => +"log"]));
   Put ("log_raw.txt", Git_Text ([+"log", +"--pretty=raw"]));
   Put ("ids.txt", Git_Text ([+"log", +"--format=%H"]));
   Check ("stdin short", [1 => +"shortlog"], Input => F.Read_Raw_File ("log_short.txt"), Save_State => False);
   Check ("stdin short -s", [+"shortlog", +"-s"], Input => F.Read_Raw_File ("log_short.txt"), Save_State => False);
   Check ("stdin short -sne", [+"shortlog", +"-sne"], Input => F.Read_Raw_File ("log_short.txt"), Save_State => False);
   Check ("stdin full", [1 => +"shortlog"], Input => F.Read_Raw_File ("log_full.txt"), Save_State => False);
   Check ("stdin raw", [+"shortlog", +"-s"], Input => F.Read_Raw_File ("log_raw.txt"), Save_State => False);
   Check ("stdin raw -c", [+"shortlog", +"-sc"], Input => F.Read_Raw_File ("log_raw.txt"), Save_State => False);
   Check ("stdin full -c", [+"shortlog", +"-sc"], Input => F.Read_Raw_File ("log_full.txt"), Save_State => False);
   Check ("stdin ids", [1 => +"shortlog"], Input => F.Read_Raw_File ("ids.txt"), Save_State => False);
   Check ("stdin -w", [+"shortlog", +"-w30"], Input => F.Read_Raw_File ("log_short.txt"), Save_State => False);
   Check ("stdin --group=trailer", [+"shortlog", +"--group=trailer:x"], Input => F.Read_Raw_File (
      "log_short.txt"), Save_State => False);
   Check ("stdin --group=format", [+"shortlog", +"--group=%an"], Input => F.Read_Raw_File (
      "log_short.txt"), Save_State => False);
   Check ("stdin multi", [+"shortlog", +"--group=author", +"--group=committer"], Input => F.Read_Raw_File (
      "log_short.txt"), Save_State => False);
end Check_Shortlog;
