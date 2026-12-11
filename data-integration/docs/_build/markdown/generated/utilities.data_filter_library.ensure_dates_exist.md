# utilities.data_filter_library.ensure_dates_exist

### utilities.data_filter_library.ensure_dates_exist(start_date, end_date)

Insert the `dim_time` rows covering `[start_date, end_date]`.

Delegates to `utilities.burden_expansion.ensure_dim_time` — the single
writer of `dim_time` — so `season` is NULL here exactly as it is
everywhere else. This function previously wrote a hard-coded
`'dry' if month in [11,12,1,2,3] else 'wet'`, which contradicts the
documented policy and is wrong for bimodal and southern-hemisphere regimes.
