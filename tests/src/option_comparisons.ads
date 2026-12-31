package Option_Comparisons is
   type Scenario is
     (Commit_Options, Checkout_Options, Add_Options, Rebase_Options, Diff_Options,
      Log_Options, Show_Options, Blame_Options, Describe_Options, Shortlog_Options,
      Grep_Options, Notes_Options, Tag_Options, Branch_Options, Stash_Options,
      Worktree_Options, Repair_Options);
   function Run (Base : String; Test : Scenario; Reference : Boolean) return String;
end Option_Comparisons;
