package Native_Comparisons is
   type Scenario is (Rerere, Merge_Conflict, Bisect, Show_Branch,
                     Status_Blame, Diff_Engine,
                     Rename_Merge, Merge_Classes,
                     Merge_File, Bisect_Run, Queries,
                     Merge_Tree, Subtree, History, Merge_Index);
   function Run (Base : String; Test : Scenario; Reference : Boolean) return String;
end Native_Comparisons;
