# database.geoutils.get_country_from_coords

### database.geoutils.get_country_from_coords(lat: [float](https://docs.python.org/3/builtins/functions.html#float), lon: [float](https://docs.python.org/3/builtins/functions.html#float)) → [Tuple](https://docs.python.org/3/library/typing.html#typing.Tuple)[[str](https://docs.python.org/3/builtins/stdtypes.html#str) | [None](https://docs.python.org/3/builtins/constants.html#None), [str](https://docs.python.org/3/builtins/stdtypes.html#str) | [None](https://docs.python.org/3/builtins/constants.html#None)]

Country name and ISO2 for a coordinate, or `(None, None)`.

Point-in-polygon against the configured level-0 boundaries first; the reverse
geocoder only when no boundary index is loadable.
